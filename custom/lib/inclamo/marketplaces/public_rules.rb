# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What may not stand in an answer everybody reads (capability
    # rozetka-questions-and-reviews): a variable, an email address, a phone, a web
    # address or the number of an order. Meta::PublicText knows variables, orders
    # and the ways people write an address or a phone; Text knows addresses of
    # sites, and numbers as they are written in Ukraine.
    #
    # Both take a long number for a phone, and two kinds of those are none. An order
    # of a marketplace has about as many digits as a phone. And whoever answers
    # about a product names its standards, its code and its model.
    module PublicRules
      # Characters. Rozetka names no limit, so this is ours.
      LIMIT = 2_000

      # "ГОСТ 30494-2011", "ДСТУ Б В.2.6-189:2013", "ISO 9001:2015"
      STANDARD = %r{(?<!\p{L})(?:ГОСТ|ДСТУ|ТУ|ISO|IEC|DIN|EN)(?:[\s/-]{1,2}(?:ISO|IEC|EN|\p{Lu}{1,2}\.?)){0,3}
                    [\s№\#]{0,3}(?!0)\d{1,8}(?:[.:/-]\d{1,8}){0,5}(?![\s().-]{0,2}\d)}x
      # "Код: 440325200", "модель № 440325200". What begins as a phone does, or is
      # written in groups as one, is a phone after these words too.
      CODE = /(?<!\p{L})(?:код|code|артикул|article|модель|model)[\s.:№#-]{0,4}(?!0|380\d{9}(?!\d))\d{3,14}(?![\s().-]{0,2}\d)/i
      OF_PRODUCTS = Regexp.union(STANDARD, CODE)

      # The number of an order, in one piece. A shorter one after the sign alone is
      # a lamp's or a shade's: "№ 1004".
      LONG = /(?<!\d)[1-9]\d{6,9}(?!\d)/
      SIGNED = /#\s{0,2}#{LONG}/

      class << self
        # [a code, the piece of the text where it can be shown], or nil.
        def problem(text, rules)
          code = Meta::PublicText.problem(text, limit: LIMIT)
          return [code] if %i[empty too_long variables].include?(code)

          plain = Meta::PublicText.plain(text)
          return [:email] if plain.match?(Meta::PublicText::EMAIL)

          of_numbers(plain) || of_addresses(text, rules) || ([:order] if orders(without_harmless(plain)).any?)
        end

        private

        def of_numbers(plain)
          bare = without_harmless(plain)
          return [:order] if bare.match?(SIGNED) || orders(bare).any?(LONG)

          [:phone] if Meta::PublicText.problem(bare, limit: Float::INFINITY) == :contact_details
        end

        def of_addresses(text, rules)
          link = Text.fragment(text, rules.with(links: false, contacts: true, forbidden: []))
          return [:link, link] if link

          contact = Text.fragment(text.gsub(OF_PRODUCTS, ' | '), rules.with(links: true, contacts: false, forbidden: []))
          [contact.include?('@') ? :email : :phone, contact] if contact
        end

        # An order's word with its number, of each that is named.
        def orders(bare)
          bare.scan(Meta::PublicText::ORDER_NUMBER)
        end

        def without_harmless(plain)
          plain.gsub(OF_PRODUCTS, ' | ').gsub(Meta::PublicText::HARMLESS, ' | ')
        end
      end
    end
  end
end
