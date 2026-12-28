# frozen_string_literal: true

module Inclamo
  module Meta
    # What the AI is told of the product or link the team bound to a post, and
    # what its answer is held to (capability meta-comment-agent): the store's own
    # word of this moment, or nothing. Without a product nothing is known of a
    # price or a stock.
    class PostFacts
      # Values that are looked at together, "38, 39, 40 in brown and black".
      MANY = 20

      # `product`: a Shopify::ProductOffer; `link`: the address chosen instead.
      attr_reader :product, :link

      # Of an Inclamo::MetaCommentPost. The store may be asked.
      def self.of(post)
        binding = post.chosen
        product = Shopify::ProductOffer.of(binding.account_id, binding.product_gid) if binding&.product_gid
        new(product: product, link: binding&.url)
      end

      def initialize(product: nil, link: nil)
        @product = product
        @link = link
      end

      # The product as the AI service is told of it: without what only the check
      # of its answer needs.
      def told
        product&.except(:variants)
      end

      def addresses
        [product&.fetch(:url), link].compact
      end

      def price
        product && product[:price]&.to_d
      end

      def currency
        product && product[:currency]
      end

      # "42", "Brown": those of all its options, also the ones that are sold out.
      def values
        return [] unless product

        (variants ? variants.flat_map(&:first) : product[:options].flat_map { |option| option[:values] }).uniq
      end

      # Those of them that the text names, in whatever form.
      def named(text)
        left = text
        values.sort_by { |value| -value.length }.select do |value|
          pattern = /(?<![[:alnum:]])#{WordForms.of(value)}(?![[:alnum:]])/i
          left.match?(pattern).tap { left = left.gsub(pattern, ' ') }
        end
      end

      # Whether the product can be bought in each of these values, one of every
      # option at a time: true, false, :partly, or nil when nobody knows. The
      # store may have more variants than were read. Without a value: whether it
      # can be bought in whichever anybody may mean.
      def for_sale(named)
        return unless product
        return false unless product[:available]
        return if variants.nil? || named.size > MANY
        return variants.all?(&:last) || nil if named.empty?

        found = wanted(named).map { |values| variants.any? { |has, sold| sold && (values - has).empty? } }.uniq
        found.size == 1 ? found.first : :partly
      end

      private

      # [[["42", "Brown"], true], ...], or nil.
      def variants
        product[:variants]
      end

      # "42 and 43 in brown" are ["42", "Brown"] and ["43", "Brown"].
      def wanted(named)
        options = variants.map(&:first).transpose
        first, *others = named.group_by { |value| options.index { |values| values.include?(value) } }.values
        first.product(*others)
      end
    end
  end
end
