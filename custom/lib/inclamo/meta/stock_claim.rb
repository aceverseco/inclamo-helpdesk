# frozen_string_literal: true

module Inclamo
  module Meta
    # What a text says of the stock, held against what the store says of it
    # (capability meta-comment-agent): that something can be bought or that it
    # cannot, of the whole product or of the values that are named, "42 in
    # brown". When some of it is sold out, a text that names no value the store
    # knows may mean any: "Yes, in stock" to somebody who asked for that one.
    module StockClaim
      # `denied` and `said`: it is not there; it is. `named`: the values in the
      # same breath, `beside`: those a comma away.
      Claim = Struct.new(:denied, :said, :named, :beside)

      WORD = ->(words) { /(?<!\p{L})(?:#{words})(?!\p{L})/ix }
      STOCK = WORD.call(<<~'WORDS')
        (?:in|out\sof)\sstock|sold\sout|(?:un)?available|availability|наявн\p{L}+|розпродан\p{L}*|закінчи\p{L}+|
        наличи\p{L}+|распродан\p{L}*|закончи\p{L}+
      WORDS
      NONE = WORD.call(<<~'WORDS')
        out\sof\sstock|sold\sout|unavailable|(?:not|no\slonger|\p{L}+n['’]t)\s(?:\p{L}+\s){0,2}(?:in\sstock|available)|
        розпродан\p{L}*|закінчи\p{L}+|(?:немає|нема|не|відсутн\p{L}+)\s(?:\p{L}+\s){0,3}[ву]\sнаявності|
        [ву]\sнаявності\s(?:\p{L}+\s)?(?:немає|нема)|
        распродан\p{L}*|закончи\p{L}+|(?:нет|не|отсутств\p{L}+)\s(?:\p{L}+\s){0,3}в\sналичии|в\sналичии\s(?:\p{L}+\s)?нет
      WORDS
      # The same in words that may also mean something else.
      HAVE = WORD.call(<<~'WORDS')
        we(?:\s(?:do|also|still))?\shave|we['’]ve|have\s(?:it|them|this|these|those|that|your)|there\s(?:is|are)|stock|warehouse|
        (?<!якщо\s)є(?!\s(?:за)?питанн)|маємо|склад(?:і|ах|у|ом|е)?|(?<!если\s)есть(?!\sвопрос)|имеем|име[ею]тся
      WORDS
      HAVE_NOT = WORD.call(<<~'WORDS')
        (?:do|does)(?:\snot|n['’]t)\shave|have\sno|no\slonger|немає|нема|не\sмаємо|нет|не\sимеем
      WORDS
      # Where one thing said of the stock ends and the next may begin.
      BREAK = /(?<=[.!?;,])\s+|\n+|\s(?=(?:but|however|while|але|проте|натомість|но|зато)\s)/i

      module_function

      # Whether all it says is so: true, false, or nil when that cannot be told.
      # `widely`: for a text that nobody will look at. A word that only may be
      # about the stock counts then, and a value that is named is said to be there.
      def right?(text, facts, widely: false)
        none, some = widely ? [Regexp.union(NONE, HAVE_NOT), Regexp.union(STOCK, HAVE)] : [NONE, STOCK]
        claims, values = claims(text, facts, none, some)
        claims << Claim.new(false, true, values, []) if widely && claims.empty? && values.any?
        answers = claims.map { |claim| so?(claim, facts) }
        answers.include?(false) ? false : answers.all? || nil
      end

      # The claims, and the values that belong to none of them.
      def claims(text, facts, none, some)
        beside = []
        found = text.split(BREAK).each_with_object([]) do |part, all|
          denied = part.match?(none)
          said = part.gsub(none, ' ').match?(some)
          named = facts.named(part)
          next beside |= named unless denied || said

          all << Claim.new(denied, said, named, beside)
          beside = []
        end
        found.last.beside |= beside if found.any?
        [found, beside]
      end

      def so?(claim, facts)
        gone = facts.for_sale([]) == false
        # Which of the two is said of what?
        return (false if gone) if claim.denied && claim.said
        return claim.denied if gone

        right = ->(values) { facts.for_sale(values).then { |sold| sold.nil? ? nil : sold == claim.said } }
        # "43? Sorry, sold out."
        return right.call(claim.beside) || nil if claim.named.empty? && claim.beside.any?

        first = right.call(claim.named)
        first && claim.beside.any? ? right.call(claim.named | claim.beside) || nil : first
      end
      private_class_method :claims, :so?
    end
  end
end
