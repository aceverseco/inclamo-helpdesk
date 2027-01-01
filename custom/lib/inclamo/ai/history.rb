# frozen_string_literal: true

module Inclamo
  module Ai
    # What the agent reads of a conversation (design D6): its state and its
    # last public messages, oldest first, with their files, and the number of
    # files the shopper sent in all of it. Private notes, activity messages and
    # Chatwoot's own template messages are left out. A reply that did not arrive
    # is marked, in every channel: the shopper does not have it. `channel` is the external
    # channel's own (Inclamo::ExternalChannels), "tiktok_shop" for a TikTok
    # Shop conversation (docs/ai-connector.md §5.5), "whatsapp" for one of a
    # WhatsApp number (§5.7), else nil. A channel may add facts of its own: a
    # marketplace's says who is on the other side, what the dialog is about and
    # what a reply may hold (§5.8).
    class History
      WHATSAPP = 'whatsapp'
      DEFAULT_LIMIT = 30
      MAX_LIMIT = 100

      def initialize(conversation, connection, limit: nil)
        @conversation = conversation
        @connection = connection
        @limit = limit.to_i.positive? ? [limit.to_i, MAX_LIMIT].min : DEFAULT_LIMIT
      end

      def as_json(*)
        {
          id: @conversation.display_id,
          channel: channel,
          **facts,
          status: @conversation.status,
          inbox_id: @conversation.inbox_id,
          priority: @conversation.priority,
          labels: @conversation.label_list.to_a,
          shopper_files: Attachment.where(message_id: public_messages.incoming.select(:id)).count,
          messages: recent.map { |message| present(message) }
        }
      end

      private

      # A WhatsApp number of either provider Chatwoot knows, Meta's Cloud API or
      # 360dialog: the 24-hour window, the formatting and the hand-over of an
      # undelivered message (Inclamo::AiAgentListener) go by the same type.
      # WhatsApp through Twilio is an inbox of another type and has no hand-over.
      def channel
        return external.channel(@conversation) if external

        WHATSAPP if @conversation.inbox.channel_type == 'Channel::Whatsapp'
      end

      def facts
        external ? Inclamo::ExternalChannels.add(external, :ai_facts, @conversation) : {}
      end

      def external
        return @external if defined?(@external)

        @external = Inclamo::ExternalChannels.of_conversation(@conversation)
      end

      def public_messages
        @conversation.messages.where(message_type: %i[incoming outgoing], private: false)
      end

      def recent
        public_messages.includes(:sender, attachments: { file_attachment: :blob })
                       .reorder(created_at: :desc, id: :desc).limit(@limit).to_a.reverse
      end

      def present(message)
        {
          id: message.id,
          created_at: message.created_at.utc.iso8601,
          role: role(message),
          text: message.content.to_s,
          files: message.attachments.sort_by(&:id).map { |attachment| file(attachment) },
          **(message.outgoing? && message.failed? ? { undelivered: true } : {})
        }
      end

      def role(message)
        return 'shopper' if message.incoming?
        return 'agent' if @connection.agent_bot?(message.sender)

        'team'
      end

      def file(attachment)
        attached = attachment.file.attached?
        {
          id: attachment.id,
          file_type: attachment.file_type,
          content_type: attached ? attachment.file.content_type : nil,
          file_size: attached ? attachment.file.byte_size : nil,
          url: attached ? attachment.file_url : attachment.external_url
        }
      end
    end
  end
end
