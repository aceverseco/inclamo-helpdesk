# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # One event of Meta's may carry several messages and statuses, of several
    # customers and even of several numbers; Chatwoot reads the first of each
    # list and drops the rest. Here it is taken apart into events with one
    # message or one status, in Meta's order.
    module EventParts
      # An event with nothing to take apart is answered as it is.
      def self.of(event)
        return [event] unless event[:entry].is_a?(Array)

        parts = event[:entry].grep(Hash).flat_map do |entry|
          Array.wrap(entry[:changes]).grep(Hash).flat_map do |change|
            values(change[:value]).map { |value| part(event, entry, change, value) }
          end
        end
        parts.many? ? parts : [event]
      end

      # Only what the work on it reads: the rest of the request may repeat the
      # whole event.
      def self.part(event, entry, change, value)
        event.slice(:object, :phone_number).merge(entry: [entry.merge(changes: [change.merge(value: value)])])
      end
      private_class_method :part

      def self.values(value)
        return [value] unless value.is_a?(Hash)

        statuses = Array.wrap(value[:statuses])
        # A change of a customer's id stays with the one message beside it, as
        # Chatwoot has it, and goes first when there are more.
        changes, messages = Array.wrap(value[:messages]).partition { |message| message[:type] == 'system' }
        return [value] if messages.size + statuses.size + (messages.empty? && changes.any? ? 1 : 0) < 2

        of_messages(value.except(:statuses), changes, messages) +
          statuses.map { |status| value.except(:messages).merge(statuses: [status], contacts: named(recipient_ids(status), value)) }
      end
      private_class_method :values

      def self.of_messages(value, changes, messages)
        own = messages.map { |message| value.merge(messages: [message], contacts: sender_of(message, messages, value)) }
        changes.any? ? [value.merge(messages: changes), *own] : own
      end
      private_class_method :of_messages

      # The contact the message is from: Chatwoot takes the first of the list
      # for the sender, whoever wrote.
      def self.sender_of(message, messages, value)
        own = named(sender_ids(message), value)
        return own if own.any?

        contacts = Array.wrap(value[:contacts])
        contacts.one? && messages.map { |one| sender_ids(one) }.uniq.one? ? contacts : []
      end
      private_class_method :sender_of

      def self.named(ids, value)
        Array.wrap(value[:contacts]).select { |contact| ids.intersect?(contact.values_at(:wa_id, :user_id, :parent_user_id).compact_blank) }.first(1)
      end
      private_class_method :named

      def self.sender_ids(message)
        message.values_at(:from, :from_user_id, :from_parent_user_id).compact_blank
      end
      private_class_method :sender_ids

      def self.recipient_ids(status)
        status.values_at(:recipient_id, :recipient_user_id, :recipient_parent_user_id).compact_blank
      end
      private_class_method :recipient_ids
    end
  end
end
