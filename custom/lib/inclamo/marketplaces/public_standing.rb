# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Whether the shop can answer a question or a review now, and if not, why
    # (capability rozetka-questions-and-reviews). The page and the answer itself ask
    # the same.
    class PublicStanding
      # `texts` are all of the entry, in their order.
      def initialize(entry, texts)
        @entry = entry
        @texts = texts
      end

      # Nil, or:
      #   not_connected  the platform is not asked for this shop now;
      #   unpublished    buyers cannot see the entry;
      #   unconfirmed    nobody knows whether the last answer has arrived;
      #   cabinet        the one answer it takes was blocked, and is changed there;
      #   answered       it has the one answer it takes;
      #   no_text        nothing was said in it.
      def refusal
        return :not_connected unless @entry.connection.connected?
        return :unpublished if @entry.closed
        return :unconfirmed if @texts.any?(&:unconfirmed?)

        after_one_answer || (:no_text if @texts.none?(&:asking?))
      end

      private

      def after_one_answer
        return unless Marketplaces.adapter_class(@entry.connection.platform).answered_once?(@entry)

        last = @texts.select(&:shop?).reject(&:refused?).last
        (last.blocked? ? :cabinet : :answered) if last
      end
    end
  end
end
