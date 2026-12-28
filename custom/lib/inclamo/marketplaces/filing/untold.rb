# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # Chatwoot tells the team, the merchant's rules and the AI agent of a
      # message once it is saved. Where the process stops between the two, or
      # what it tells them through is away, nothing in its tables says so. So
      # the key of a message, and the row of a dialog whose conversation begins,
      # are saved as `untold` with them, and lose that after Chatwoot's
      # callbacks (Inclamo::MarketplaceMessageKey, Inclamo::MarketplaceThread).
      # What still has it when the dialog is read next is told here as it would
      # have been: a message may be told of twice that way.
      #
      # It comes before what is new in the dialog, so what fails each time is
      # given up with the third try, as a message that cannot be filed is (Keys):
      # it stands in the conversation, and what is written after it comes in.
      class Untold
        # Somebody else may be telling of one that is younger.
        AT_WORK = 10.seconds

        # Answers false where another worker is at it right now.
        def self.tell(thread)
          new(thread).tell
        end

        def initialize(thread)
          @thread = thread
        end

        def tell
          marked = [*(@thread if @thread.untold?), *keys]
          return true if marked.empty?
          return false if marked.any? { |one| one.updated_at > AT_WORK.ago }

          conversation ? tell_of(conversation) : marked.each(&:told!)
          true
        end

        private

        def keys
          @keys ||= @thread.message_keys.where(untold: true).order(:chatwoot_message_id).to_a
        end

        def conversation
          @conversation ||= Conversation.find_by(id: @thread.conversation_id)
        end

        # The methods are the ones Chatwoot's models call after a commit.
        def tell_of(conversation)
          active_at = conversation.last_activity_at
          telling(@thread) { conversation.send(:notify_conversation_creation) } if @thread.untold?
          messages = Message.unscoped.where(id: keys.map(&:chatwoot_message_id), conversation_id: conversation.id).index_by(&:id)
          keys.each do |key|
            message = messages[key.chatwoot_message_id]
            message&.conversation = conversation
            telling(key) { message&.send(:execute_after_create_commit_callbacks) }
          end
          Place.keep_latest_activity(conversation, active_at, heard: messages.each_value.any?(&:incoming?))
        end

        # `marked` is the row that says it is untold.
        def telling(marked)
          yield
          marked.told!
        rescue *NOT_THE_MESSAGE
          raise
        rescue StandardError => e
          raise if @thread.failures < Keys::TRIES - 1

          marked.told!
          Rails.logger.warn("[inclamo] nobody was told of #{marked.class.name} #{marked.id}: #{e.class.name} at #{e.backtrace&.first}")
        end
      end
    end
  end
end
