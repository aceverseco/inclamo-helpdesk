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
        # for so long, and that Sidekiq does not have, holds up no other reply.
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

          # Its job is here, however long it was on its way.
          def came!(message_id)
            now = Time.current
            # rubocop:disable Rails/SkipsModelValidations
            Inclamo::MarketplaceMessageKey.promised.of_reply(message_id).update_all(check_at: now + HELD, updated_at: now)
            # rubocop:enable Rails/SkipsModelValidations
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

          # Whether a reply before this one is still coming: its job was here a
          # moment ago, or is still waiting for its turn. After a stop, or while the
          # queue is behind, that may take longer than any time we could name. At the
          # `first` coming of this reply's own job the other's may just have been
          # taken out of the queue, and is seen a second later.
          def before?(thread, message, first: false)
            promised = thread.message_keys.promised.where(chatwoot_message_id: ...message.id)
            replies = Message.unscoped.sent.where(id: promised.select(:chatwoot_message_id)).reject(&:deleted).map(&:id)
            return false if replies.empty?

            first || promised.exists?(chatwoot_message_id: replies, updated_at: COMING.ago..) || queued(replies).any?
          end

          # Those of these replies that must not be given up: their job is still to
          # come. A queue that is far behind is not looked through.
          def still_to_come(message_ids)
            return [] if message_ids.empty?

            queue_behind? ? message_ids : queued(message_ids)
          end

          def queue_behind?
            Sidekiq::Queue.new(SendReplyJob.queue_name).latency > BEHIND
          end

          private

          # Those whose job Sidekiq has. One that is put off (a reply with files,
          # one that comes again, one that failed) is in a set of its own until
          # Sidekiq looks there, seconds after its time and after every start. The
          # queue comes last, for a job goes from there to here meanwhile. One that
          # is to come much later counts as lost.
          def queued(message_ids)
            put_off = [Sidekiq::RetrySet.new, Sidekiq::ScheduledSet.new].flat_map do |set|
              set.scan(SendReplyJob.name).select { |job| job.at <= COMING.from_now }
            end
            message_ids & [*put_off, *Sidekiq::Queue.new(SendReplyJob.queue_name)].map { |job| reply_of(job) }
          end

          def reply_of(job)
            job['args'].dig(0, 'arguments', 0) if job['wrapped'].to_s == SendReplyJob.name
          end
        end
      end
    end
  end
end
