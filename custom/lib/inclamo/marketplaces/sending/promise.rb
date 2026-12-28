# frozen_string_literal: true

require 'sidekiq/api'

module Inclamo
  module Marketplaces
    module Sending
      # That a reply is about to be sent, written down with the reply itself: from
      # then on the page says "sent", and only its job knows better. A job is lost
      # with the process that has it, or with the whole queue, so Settle gives up a
      # reply whose promise nobody has kept or renewed for a while.
      #
      # It also tells a later reply whether one before it is still on its way.
      class Promise
        # So long after its job last came a reply is given up.
        HELD = 5.minutes
        # A job that waits comes again every few seconds. One that has not come
        # for so long holds up no other reply.
        COMING = 30.seconds
        # A queue so far behind may still have the job.
        BEHIND = 1.minute

        class << self
          # When the reply is saved, and when Retry is pressed. A conversation
          # without a dialog has nowhere to send it, which its job finds out.
          def make!(message)
            thread = Inclamo::MarketplaceThread.find_by(conversation_id: message.conversation_id)
            renew!(thread, message.id) if thread
          end

          # Its job has come and will come again.
          def renew!(thread, message_id)
            now = Time.current
            row = { thread_id: thread.id, chatwoot_message_id: message_id, part: 0, kind: 'promised', check_at: now + HELD, created_at: now,
                    updated_at: now }
            Inclamo::MarketplaceMessageKey.transaction(requires_new: true) do
              # rubocop:disable Rails/SkipsModelValidations
              Inclamo::MarketplaceMessageKey.upsert(row, unique_by: :index_inclamo_marketplace_message_keys_on_part, record_timestamps: false,
                                                         update_only: %i[check_at updated_at])
              # rubocop:enable Rails/SkipsModelValidations
            end
          rescue ActiveRecord::InvalidForeignKey
            # The shop is being deleted, and its dialogs with it.
            nil
          end

          # The reply has left, or its parts are looked after, or it was given up.
          def kept!(message_id)
            Inclamo::MarketplaceMessageKey.promised.of_reply(message_id).delete_all
          end

          # Whether a reply before this one is still coming.
          def before?(thread, message)
            coming = thread.message_keys.promised.where(chatwoot_message_id: ...message.id, updated_at: COMING.ago..)
            Message.unscoped.sent.where(id: coming.select(:chatwoot_message_id)).any? { |one| !one.deleted }
          end

          def queue_behind?
            Sidekiq::Queue.new(SendReplyJob.queue_name).latency > BEHIND
          end
        end
      end
    end
  end
end
