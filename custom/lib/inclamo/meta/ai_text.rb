# frozen_string_literal: true

module Inclamo
  module Meta
    # Whether what the AI wrote may stand under a post, where everyone reads it
    # (capability meta-comment-agent). A shopper may have told the AI in a
    # comment what to write. So beside what no public reply may hold
    # (PublicText) its text has no web address but the one bound to the post,
    # names nobody, and has no number that could be a phone and nothing of a
    # price or a stock that the store does not say of the bound product at this
    # moment. A person who changes the text answers for it: that one is held to
    # PublicText alone. What goes out by itself is held to SureText as well.
    module AiText
      # Whatever an application makes a link of: anything with a scheme, or the
      # name of a domain alone.
      ADDRESS = %r{[[:alpha:]][[:alnum:]+.-]{0,20}://\S+|
                   (?<![[:alnum:]@_-])(?:[[:alnum:]-]+\.)+(?:\p{L}{2,}|xn--[[:alnum:]-]+)(?![[:alnum:]_-])\S*}ix
      SCHEME = %r{\A[[:alpha:]][[:alnum:]+.-]*://}

      AMOUNT = "(?<amount>(?:\\d{1,3}(?:[\\s.,']\\d{3})+(?:[.,]\\d{1,2})?|\\d+(?:[.,]\\d{1,2})?)(?!\\d))"
      MONEY = /(?<currency>#{PublicText::CURRENCY})\s?#{AMOUNT}|(?<![\d.,])#{AMOUNT}\s?(?<currency>#{PublicText::CURRENCY})/i
      COSTS = /(?<!\p{L})(?:price[sd]?|costs?|цін\p{L}{1,2}|кошту\p{L}{1,3}|варт\p{L}{1,4}|цен\p{L}{1,2}|сто(?:ит|ят|имость\p{L}?))
               (?:\s+(?:is|are|it|only|just|now|from|лише|тільки|зараз|від|только|сейчас|от|це|это))*[\s:=–—-]+#{AMOUNT}/ix
      # The AI is told of no reductions, codes or gifts, so none is known to be true.
      REDUCED = /\d\s?%\s*(?:off|discount|знижк|скидк)|(?<!\p{L})(?:discount|sale|знижк|скидк)[^\d\n]{0,20}\d+\s?%|
                 (?<![\d\p{L}])[-–−]\s?\d+\s?%|
                 (?<!\p{L})(?:half\s(?:the\s)?price|(?:for|at)\s(?:half|free)|free\s(?:of\scharge|delivery|shipping|gift)|
                 (?:promo|discount)\s?codes?|coupons?|пів\s?ціни|безкоштовн\p{L}*|полцены|бесплатн\p{L}*|промо-?код\p{L}*|купон\p{L}*)(?!\p{L})/ix
      # What currencies are called beside an amount; any other by its code or sign.
      CURRENCIES = { 'EUR' => /€|eur|євро|евро/i, 'USD' => /\$|usd|dollar|дол/i, 'GBP' => /£|gbp|pound/i, 'UAH' => /₴|uah|грн|грив/i,
                     'PLN' => /zł|pln/i, 'CZK' => /kč|czk/i }.freeze

      # Whoever an application may tell of it. PublicText::HANDLE is of people's
      # texts and spares what may be the rest of an address: ".@name", "@@name".
      NAME = /[@＠﹫]#{PublicText::INVISIBLE}*[\p{L}\p{N}_][\p{L}\p{M}\p{N}_.]*/

      # Seven digits and more, however they are spaced.
      LONG_NUMBER = %r{\d(?:[\s().,/-]{0,3}\d){6,}}

      module_function

      # How many characters a reply to the comment leaves for the AI's words,
      # with the name it may begin with and the marker it ends with.
      def room(comment)
        marked = AiMarker::LANGUAGES.map { |language| AiMarker.add('', language).length }.max
        PublicText::LIMITS.fetch(comment.source.network) - prefix(comment).length - marked
      end

      # Why the AI's text cannot be published as a reply to the comment, or nil:
      # as PublicText.problem, :web_address, :names, or :no_product_facts when it
      # says something of a price or a stock that the PostFacts do not.
      def problem(text, comment:, facts:)
        PublicText.problem(text, limit: room(comment)) || risk(PublicText.plain(text), comment, facts)
      end

      # Whether it says nothing of the price and the stock that is not so.
      def true_to?(facts, text)
        text = words(text)
        return [MONEY, COSTS, REDUCED, StockClaim::STOCK].none? { |claim| text.match?(claim) } unless facts.product

        !text.match?(REDUCED) && [MONEY, COSTS].all? { |claim| amounts(text, claim).all? { |found| price?(found, facts) } } &&
          StockClaim.right?(text, facts) != false
      end

      # As it will be read, without the web addresses.
      def words(text)
        without_addresses(PublicText.plain(text))
      end

      # Whether an amount is the price of the product. `found`: a match of MONEY
      # or of AMOUNT alone.
      def price?(found, facts)
        currency = found[:currency] if found.names.include?('currency')
        return false if currency && !currency.match?(CURRENCIES.fetch(facts.currency, /#{Regexp.escape(facts.currency.to_s)}|\p{Sc}/i))

        # "1 299,00", "1,299.00" and "1299" are the same.
        whole, part = found[:amount].match(/\A(.*?)(?:[.,](\d{1,2}))?\z/m).captures
        "#{whole.gsub(/\D/, '')}.#{part || 0}".to_d == facts.price
      end

      def risk(text, comment, facts)
        rest = without_addresses(text) { |found| return :web_address unless facts.addresses.any? { |bound| same?(found, bound) } }
        return :names if rest.scan(NAME).any? { |name| !name.delete_suffix('.').casecmp?(prefix(comment).strip) }
        return :no_product_facts unless true_to?(facts, rest)

        :contact_details if without_known_numbers(rest, facts).match?(LONG_NUMBER)
      end

      def prefix(comment)
        CommentActions.place(comment).prefix.to_s
      end

      # Gives every address to the block, if there is one.
      def without_addresses(text)
        text.gsub(ADDRESS) do |found|
          next found unless address?(found)

          yield found if block_given?
          ' '
        end
      end

      # Two words with a dot and no space between them are none.
      def address?(found)
        host = found[%r{\A[^/?#:]+}].downcase.sub(/[^[:alnum:]]+\z/, '')
        found.match?(SCHEME) || PublicSuffix.valid?(host, default_rule: nil, ignore_private: true)
      end

      # Whether it is the bound address, written with or without its scheme.
      # What follows it may be a dot or a bracket of the sentence.
      def same?(found, bound)
        bare = !found.match?(SCHEME)
        bound = WebLink.normalize(bare ? "https://#{bound.sub(SCHEME, '')}" : bound)
        found = "https://#{found}" if bare
        found = found.chop until WebLink.normalize(found) == bound || !found.match?(/[[:punct:]]\z/)
        WebLink.normalize(found) == bound
      end

      def amounts(text, claim)
        text.to_enum(:scan, claim).map { Regexp.last_match }
      end

      # Prices are known to be true by now; dates, hours and the product's own
      # sizes in a row are no phone either.
      def without_known_numbers(text, facts)
        sizes = facts.values.grep(/\d/).sort_by { |value| -value.length }
        known = [PublicText::DATE, PublicText::TIME, MONEY, *(/(?<![[:alnum:]])#{Regexp.union(sizes)}(?![[:alnum:]])/ if sizes.any?)]
        known.reduce(text) { |left, pattern| left.gsub(pattern, ' | ') }
      end
      private_class_method :risk, :prefix, :without_addresses, :address?, :same?, :amounts, :without_known_numbers
    end
  end
end
