# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # Writes messages of the past into a conversation as they were, with their
      # own times. They go in as rows, without Chatwoot's callbacks
      # (app/models/message.rb), as the turns of a filed call do
      # (Inclamo::Ai::Calls::FileCall): with them each would be greeted, told to
      # the merchant's rules and the team, and answered.
      class Past
        def initialize(conversation, form, keys)
          @conversation = conversation
          @form = form
          @keys = keys
        end

        def write(entries)
          return if entries.empty?

          written = Message.insert_all!(entries.map { |entry| row(entry) }, returning: %i[id source_id]) # rubocop:disable Rails/SkipsModelValidations
          ids = written.to_a.to_h { |one| one.values_at('source_id', 'id') }
          entries.each { |entry| settle(entry, ids.fetch(entry.external_id)) }
        end

        # A line of the helpdesk's own above the first message. It stands for none of
        # the platform's, so it has no key.
        def begin_with(line, before:)
          at = before - Timeline::GAP
          Message.insert_all!([{ **place, message_type: Message.message_types[:activity], status: Message.statuses[:sent], content: line, # rubocop:disable Rails/SkipsModelValidations
                                 processed_message_content: line, content_attributes: {}, created_at: at, updated_at: at }])
        end

        private

        def settle(entry, message_id)
          return @keys.filed!(entry, message_id) unless entry.unreadable

          entry.unsaid? ? @keys.passed_over!(entry, message_id) : @keys.passed_over!(entry, message_id, reason: 'past')
        end

        def row(entry)
          attributes = @form.attributes(entry, entry.files.to_a.map { |file| [file, nil] }, past: true)
          type = attributes[:message_type]
          incoming = type == :incoming
          {
            **place, message_type: Message.message_types[type],
            status: Message.statuses[attributes[:status]], content: attributes[:content], processed_message_content: attributes[:content],
            content_attributes: attributes[:content_attributes], source_id: attributes[:source_id],
            sender_type: ('Contact' if incoming), sender_id: (@conversation.contact_id if incoming),
            created_at: entry.at, updated_at: entry.at
          }
        end

        def place
          { account_id: @conversation.account_id, inbox_id: @conversation.inbox_id, conversation_id: @conversation.id,
            content_type: Message.content_types['text'], private: false }
        end
      end
    end
  end
end
