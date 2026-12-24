# frozen_string_literal: true

module Inclamo
  module Comments
    # A product of the store offered to a commenter in a private message
    # (capability social-comments): the text a person starts from, with the title
    # and the price of this moment, and the product's address with the marks the
    # store's marketing report counts. The one place that builds the address: it
    # comes from the product's id, never from a person's or a model's text.
    #
    #   offer = Inclamo::Comments::ProductOffer.find(account, product_id)
    #   offer.draft(rules)                         # what is shown before sending
    #   offer.text_refusal(private_text, rules)    # why it cannot be sent, or nil
    #   offer.message(private_text, action)        # the text as it leaves
    #
    # `find` reads the store and raises NotAllowed when there is nothing to
    # offer. A product that is not in the online store has no address: its
    # message goes without a link.
    class ProductOffer
      UTM_MEDIUM = 'comment_dm'
      UTM_CAMPAIGN = 'inclamo_comments'
      # The marks end with the action's id, which exists only once the action was
      # written down. Until then a text is measured with the longest id there is.
      LONGEST_ID = (2**63) - 1

      # Signs that name one currency to the people who pay in it; any other
      # currency is written with its code.
      SIGNS = { 'EUR' => '€', 'GBP' => '£', 'PLN' => 'zł', 'UAH' => '₴', 'USD' => '$' }.freeze

      attr_reader :product

      def self.find(account, product_id)
        new(account, Catalogue.new(account).product(product_id))
      end

      # product: as Catalogue#product answers it.
      def initialize(account, product)
        @account = account
        @product = product
      end

      def product_id
        product[:id]
      end

      # The product's address in the online store, without the marks.
      def link
        product[:online_store_url].presence
      end

      def marked_link(platform, action_id)
        return unless link

        uri = Addressable::URI.parse(link)
        marks = { 'utm_source' => platform.to_s, 'utm_medium' => UTM_MEDIUM, 'utm_campaign' => UTM_CAMPAIGN, 'utm_content' => action_id.to_s }
        uri.query_values = uri.query_values(Array).to_a.reject { |name, _value| marks.key?(name) } + marks.to_a
        uri.to_s
      end

      # The final text of the action's message: what the person wrote, and the
      # address on a line of its own.
      def message(private_text, action)
        with_link(private_text, action.comment.platform, action.id)
      end

      def text_refusal(private_text, rules)
        return rules.private_text_refusal(private_text) if private_text.blank?

        rules.private_text_refusal(with_link(private_text, rules.name, LONGEST_ID))
      end

      # How long the message is with the longest address it may get, as the platform counts.
      def text_length(private_text, rules)
        rules.private_text_length(with_link(private_text, rules.name, LONGEST_ID))
      end

      # The lowest price among what can be bought now, or among everything when
      # nothing can: { amount:, currency:, from: }, `from` when others cost more.
      def price
        prices = (variants.select { |variant| variant[:available_for_sale] }.presence || variants).pluck(:price)
        return if prices.empty?

        amounts = prices.pluck(:amount)
        { amount: amounts.min_by(&:to_d), currency: prices.first[:currency], from: product[:more_variants] == true || amounts.map(&:to_d).uniq.many? }
      end

      def available?
        variants.any? { |variant| variant[:available_for_sale] }
      end

      # The text a person changes as they like, in the account's language.
      def text
        locale = Mapping.locale(@account)
        words = [product[:title], price_words(locale)].compact.join(', ')
        I18n.t('inclamo.comments.product.text', product: words, locale: locale)
      end

      # What the person sees before sending. `text_limit` is what is left for
      # their words beside the address.
      def draft(rules)
        {
          text: text, link: link, text_unit: rules.private_text_unit,
          text_limit: rules.private_text_limit - rules.private_text_length(with_link('', rules.name, LONGEST_ID)),
          product: { id: product_id, title: product[:title], image_url: product[:image_url], price: price, available_for_sale: available? }
        }
      end

      private

      def variants
        product[:variants] || []
      end

      def with_link(private_text, platform, action_id)
        address = marked_link(platform, action_id)
        address ? "#{private_text.strip}\n#{address}" : private_text.strip
      end

      def price_words(locale)
        return unless price

        sign = SIGNS[price[:currency]]
        money = I18n.t('inclamo.comments.product.money', locale: locale)
        money = money.merge(format: '%n %u') unless sign
        # The store writes an amount with its currency's own decimals.
        precision = price[:amount].to_s[/\.(\d+)\z/, 1].to_s.length
        written = ActiveSupport::NumberHelper.number_to_currency(price[:amount], **money, unit: sign || price[:currency].to_s, precision: precision)
        price[:from] ? I18n.t('inclamo.comments.product.price_from', price: written, locale: locale) : written
      end
    end
  end
end
