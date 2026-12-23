# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # A product of the store as the agent reads and offers it (capability
      # social-comments), with the price and the stock of this moment
      # (ProductOffer). The agent names it by Shopify's number or global id.
      class Product
        # Words of a title that name nothing.
        FILLERS = %w[and for the with].freeze
        ONLY_VARIANT = 'Default Title'

        attr_reader :offer, :variant_id

        delegate :product_id, to: :offer

        # Raises NotAllowed when the store has no such product or cannot be asked.
        def self.find(account, product_id, variant_id = nil)
          new(ProductOffer.find(account, gid('Product', product_id)), gid('ProductVariant', variant_id))
        end

        # The product for the agent to read, or nil when there is none to show.
        def self.shown(account, product_id, variant_id = nil)
          find(account, product_id, variant_id).as_json if product_id.present?
        rescue NotAllowed
          nil
        end

        def self.gid(type, id)
          number = id.to_s[%r{\A(?:gid://shopify/#{type}/)?(\d{1,20})\z}, 1]
          "gid://shopify/#{type}/#{number}" if number
        end

        def initialize(offer, variant_id)
          @offer = offer
          @variant_id = variant_id
        end

        def title
          offer.product[:title]
        end

        # A variant the store does not name is not for sale.
        def available?
          variant_id ? variant.present? && variant[:available_for_sale] : offer.available?
        end

        def as_json(*)
          { product_id: product_id, variant_id: variant_id, title: title, price: price&.slice(:amount, :currency), available: available? }
        end

        # Its title and price for the message that offers it.
        def line(language)
          [[title, variant_title].compact.join(', '), price_words(language)].compact.join(', ')
        end

        # Whether a comment names it: by an article number, or by two words of its
        # title (the only one of a title of one word), whatever their endings.
        def named_in?(text)
          said = words(text)
          return true if skus.any? { |sku| text.to_s.downcase.include?(sku) }

          own = words(title) - FILLERS
          own.any? && own.count { |word| said.any? { |one| same?(word, one) } } >= [own.size, 2].min
        end

        private

        def variant
          @variant ||= offer.product[:variants].to_a.find { |one| one[:id] == variant_id }
        end

        def variant_title
          variant[:title] if variant && variant[:title] != ONLY_VARIANT
        end

        def price
          variant ? variant[:price] : offer.price
        end

        def price_words(language)
          return unless price

          sign = ProductOffer::SIGNS[price[:currency]]
          money = sign&.match?(/\p{Sc}/) && sign != '₴' ? "#{sign}#{price[:amount]}" : "#{price[:amount]} #{sign || price[:currency]}"
          price[:from] ? I18n.t('inclamo.comments.product.price_from', price: money, locale: locale(language)) : money
        end

        def locale(language)
          code = language.to_s.split('-').first.to_s.downcase.to_sym
          I18n.available_locales.include?(code) && I18n.exists?('inclamo.comments.product.price_from', code) ? code : :en
        end

        def skus
          offer.product[:variants].to_a.map { |one| one[:sku].to_s.downcase }.select { |sku| sku.length >= 4 && sku.match?(/\d/) }
        end

        def words(text)
          text.to_s.downcase.scan(/[[:alnum:]]{3,}/).uniq
        end

        # The same word with another ending: "lamp" and "lamps".
        def same?(word, other)
          return true if word == other

          short, long = [word, other].sort_by(&:length)
          stem = short.length > 4 ? short.chop : short
          stem.length >= 4 && long.start_with?(stem) && long.length - short.length <= 3
        end
      end
    end
  end
end
