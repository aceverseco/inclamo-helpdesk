# frozen_string_literal: true

module Inclamo
  module Comments
    # Writes a sent private message into the conversation the person answers in
    # (capability social-comments): the inbox where Chatwoot puts what comes from
    # that person on Messenger or Instagram (#answers_inbox), and in it the
    # conversation Chatwoot's own builders would find. The message carries the
    # platform's id as its source id, so Chatwoot neither sends it again
    # (Base::SendOnChannelService) nor adds its echo as another one: Messenger's
    # echo of our app is dropped, and Instagram's is known by that id.
    #
    # Written under the lock Chatwoot's jobs take for the same person, so an
    # answer or an echo that comes at this moment opens no second conversation.
    # An echo that was faster is taken over instead of a second message.
    #
    # The comment names the message, and the direct conversation names the
    # comment's conversation (Mapping): each opens the other.
    class DirectMessage
      INSTAGRAM_TYPE = 'instagram_direct_message'
      LOCK_FOR = 5.seconds
      LOCK_TRIES = 30
      LOCK_WAIT = 0.1

      # `action`: a done private message. The ids are the platform's; it does not
      # promise them, so the commenter's own id stands in for the recipient's.
      def initialize(action:, message_id:, recipient_id:)
        @action = action
        @comment = action.comment
        @store = @comment.comment_account
        @inbox = answers_inbox
        @source_id = message_id.presence || "inclamo-comment-action-#{action.id}"
        @person_id = recipient_id.presence || @comment.author_id
      end

      # The message, or nil when it could not be written: it was sent all the
      # same, so that is logged and never raised.
      def write!
        locked do
          message = taken_over_echo || create_message!
          @action.done!(message: message)
          Mapping.link_direct_conversation!(message.conversation, @comment.thread) if @comment.thread
          message
        end
      rescue StandardError => e
        Rails.logger.error("[inclamo comments] private message #{@action.id} was sent and not written into inbox #{@inbox&.id}: #{e.class.name}")
        nil
      end

      private

      # The Page's inbox. An Instagram account may be connected with Instagram's
      # own sign-in as well, and its messages then come into that inbox
      # (Webhooks::InstagramEventsJob#find_channel).
      def answers_inbox
        own = Channel::Instagram.find_by(account_id: @store.account_id, instagram_id: @store.external_id)&.inbox if instagram?
        own || @store.direct_inbox
      end

      def create_message!
        conversation.messages.create!(
          account_id: @inbox.account_id, inbox_id: @inbox.id, message_type: :outgoing, content: @action.content, source_id: @source_id,
          sender: sender, content_attributes: Mapping.action_message_attributes(@action)
        )
      end

      # The person who sent it, or the AI agent.
      def sender
        @sender ||= Agent.sender_of(@action)
      end

      # The echo's message has no sender and counts as written outside the helpdesk.
      def taken_over_echo
        message = Message.find_by(inbox_id: @inbox.id, source_id: @source_id)
        return unless message

        attributes = message.content_attributes.to_h.except('external_echo').merge(Mapping.action_message_attributes(@action))
        message.update!(sender: sender, content_attributes: attributes)
        message
      end

      # As Messages::Facebook::MessageBuilder and the builders below
      # Messages::Instagram::BaseMessageBuilder choose it: a Page's inbox tells its
      # Instagram conversations by their type.
      def conversation
        contact_inbox = person
        mine = { account_id: @inbox.account_id, inbox_id: @inbox.id, contact_id: contact_inbox.contact_id }
        type = instagram? && @inbox.facebook? ? { type: INSTAGRAM_TYPE } : {}
        scope = Conversation.where(mine)
        scope = scope.where("additional_attributes ->> 'type' = ?", INSTAGRAM_TYPE) if type.any?
        scope = scope.where.not(status: :resolved) unless @inbox.lock_to_single_conversation
        scope.order(created_at: :desc).first || Conversation.create!(mine.merge(contact_inbox_id: contact_inbox.id, additional_attributes: type))
      end

      # The person in the Page's inbox; new there, they are the commenter's contact.
      def person
        known = { inbox_id: @inbox.id, source_id: @person_id }
        ContactInbox.find_by(known) || ContactInbox.create!(known.merge(contact: @comment.thread.contact_inbox.contact))
      rescue ActiveRecord::RecordNotUnique
        ContactInbox.find_by!(known)
      end

      def instagram?
        @store.platform == INSTAGRAM
      end

      # Chatwoot's jobs go on without the lock when they cannot get it; so does this.
      def locked(&)
        manager = ::Redis::LockManager.new
        LOCK_TRIES.times do
          held = nil
          return held if manager.with_lock(lock_key, LOCK_FOR) { held = yield }

          sleep LOCK_WAIT
        end
        yield
      end

      def lock_key
        if instagram?
          format(::Redis::Alfred::IG_MESSAGE_MUTEX, sender_id: @person_id, ig_account_id: @store.external_id)
        else
          format(::Redis::Alfred::FACEBOOK_MESSAGE_MUTEX, sender_id: @person_id, recipient_id: @store.page.page_id)
        end
      end
    end
  end
end
