# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # What staff read in place of a customer's message that Chatwoot would drop
    # or draw as an empty line: what can still be read of it, and a sentence
    # that says something is missing. A catalogue order is written out.
    class UnshownMessage
      FILES = %w[image audio voice video document sticker].freeze

      # The sentence for a file that did not come, below its caption.
      def self.lost_file(caption, account)
        [caption, Words.for(account, 'incoming.file_unavailable')].compact_blank.join("\n\n")
      end

      # `message` is Meta's, `account` whose language it is written in.
      def initialize(message, account)
        @message = message
        @account = account
        @type = message[:type].to_s
      end

      def text
        return self.class.lost_file(own_words, @account) if FILES.include?(@type)

        order = order_lines
        return order.join("\n") if order.any? && !@message.key?('errors')

        [*order, own_words].compact_blank.push(words('unavailable')).join("\n\n")
      end

      private

      # The caption of a file, or the text of the message.
      def own_words
        [block(@type)[:caption], block(@type)[:body], block('text')[:body]].grep(String).find(&:present?)
      end

      # The part of the message named after its type.
      def block(name)
        part = @message[name] if name.present?
        part.is_a?(Hash) ? part : {}
      end

      def order_lines
        return [] unless @type == 'order'

        items = Array.wrap(block('order')[:product_items]).grep(Hash).map do |item|
          words('order_item', product: item[:product_retailer_id], quantity: item[:quantity])
        end
        note = block('order')[:text]
        return [] if items.empty? && note.blank?

        [words('order'), *items, *(words('order_note', note: note) if note.present?)]
      end

      def words(key, **values)
        Words.for(@account, "incoming.#{key}", **values)
      end
    end
  end
end
