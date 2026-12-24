# frozen_string_literal: true

module Inclamo
  module Meta
    # Whether the shopper of a conversation in Messenger, or in Instagram
    # through a Page, may be answered now (capability meta-human-agent). Meta
    # counts from the shopper's last message: for 24 hours anything may be sent;
    # until seven days have passed, only a person's own reply about the same
    # request, and only once Meta has approved that for the installation's app.
    # The one place that decides it; LateReplies puts it to use.
    class ReplyWindow
      # The accounts whose people may answer late: ids separated by commas, or
      # `*`; empty by default. Until Meta approves it, a late reply reaches only
      # people with a role in the installation's Facebook app.
      ACCOUNTS_VARIABLE = 'INCLAMO_META_HUMAN_AGENT_ACCOUNTS'
      ORDINARY = 24.hours
      LATE = 7.days

      def self.offered_to?(account_id)
        ids = ENV.fetch(ACCOUNTS_VARIABLE, '').split(',').map(&:strip)
        ids.include?('*') || ids.include?(account_id.to_s)
      end

      # nil for every other channel, where Chatwoot's own rules stay.
      def self.for(conversation)
        new(conversation) if conversation.inbox.channel_type == 'Channel::FacebookPage'
      end

      # `state` is `open`, `late` or `closed`; a closed one has a `reason`
      # (`never_wrote`, `not_approved`, `too_late`), another the time it ends.
      attr_reader :state, :reason, :ends_at

      def initialize(conversation)
        @account = conversation.account
        @now = Time.current
        @state, @reason, @ends_at = decide(last_message_at(conversation))
      end

      def open?
        state == 'open'
      end

      def late?
        state == 'late'
      end

      def closed?
        state == 'closed'
      end

      # Why a message may not be sent now, in the account's language, or nil.
      # `typed`: a signed-in employee typed it in the dashboard.
      def refusal(typed:)
        why = reason || ('typed_only' if late? && !typed)
        I18n.t("inclamo.meta_replies.#{why}", locale: TiktokShop::Mapping.locale(@account)) if why
      end

      # The seconds let the dashboard notice the end without trusting its clock.
      def as_json(*)
        { state: state, reason: reason, until: ends_at, seconds_left: ends_at && (ends_at - @now).ceil }
      end

      private

      def decide(wrote_at)
        return ['closed', 'never_wrote', nil] unless wrote_at
        return ['open', nil, wrote_at + ORDINARY] if @now <= wrote_at + ORDINARY
        return ['closed', 'too_late', nil] if @now >= wrote_at + LATE
        return ['closed', 'not_approved', nil] unless self.class.offered_to?(@account.id)

        ['late', nil, wrote_at + LATE]
      end

      # A shopper who wrote in another conversation of the same inbox wrote to
      # the same Page, and Meta knows no conversations.
      def last_message_at(conversation)
        conversations = Conversation.where(contact_inbox_id: conversation.contact_inbox_id)
        Message.incoming.where(conversation_id: conversations.select(:id)).maximum(:created_at)
      end
    end
  end
end
