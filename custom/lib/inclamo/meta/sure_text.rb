# frozen_string_literal: true

module Inclamo
  module Meta
    # Whether the AI's text may stand under a post with nobody looking at it
    # first (capability meta-comment-dispatch). AiText refuses what is known to
    # be wrong, and a shopper may talk the AI into words no list of wrong ones
    # has. Here the rule is turned round: every number has to be one the store
    # gives, and a word of a price, a gift or a reduction makes the text a
    # person's to look at. A false alarm costs one look.
    module SureText
      # Those whose words are known here. A reply in another one is a draft.
      LANGUAGES = %w[en uk ru].freeze

      WORD = StockClaim::WORD
      # With one of these, the numbers beside them have to be the store's price.
      PRICED = WORD.call('(?:pric|cost|pay|charg|цін|цен|кошт|варт|стоим|плат|сплат|заплат)\p{L}*|worth|стоит|стоят')
      # Before a number: "for 42" is a price, whatever the sizes are.
      FOR = '(?:for|at|only|just|now|was|from|instead\sof|за|по|від|лише|тільки|всього|зараз|було|замість|от|только|всего|сейчас|было|вместо)'
      MONEY = WORD.call(<<~WORDS)
        #{PublicText::CURRENCY}|money|cash|cents?|pence|penn(?:y|ies)|bucks?|crowns?|z[lł]ot\\p{L}*|(?:злот|бакс|копі[йє]|копе[йе]|крон|фунт|форинт)\\p{L}*|
        цент(?:и|ів|а|ов|ы)?|тенге|гроші|грошей|деньги|денег
      WORDS
      REDUCED = WORD.call(<<~'WORDS')
        (?<!feel\s)free|gifts?|presents?|complimentary|bonus(?:es)?|codes?|coupons?|vouchers?|sales?|offers?|deals?|half|nothing|left|giveaways?|
        on\s(?:us|the\shouse)|our\s(?:expense|treat)|prizes?|rewards?|win|won|winners?|
        (?:promo|percent|discount|reduc|cheap|refund|remain|cash-?back)\p{L}*|
        (?:безкоштовн|безоплатн|подару|дару|бонус|промо|купон|ваучер|відсот|процент|знижк|знижок|знижен|розпродаж|акці|дешевш|половин|кешбек|залиш|
        останн|вигра|перемож|компенс)\p{L}*|задарма|дарма|даром|пів|код(?:у|и|ом|ів|а|ы|ов)?|приз\p{L}{0,3}|наш\s(?:рахунок|сч[её]т)|
        (?:бесплатн|безплатн|подар|скидк|скидок|снижен|распродаж|акци|дешев|полцен|к[еэ]шб[еэ]к|остал|последн|выигр|победител)\p{L}*|пол|
        дар(?:им|ит|ят|ю)
      WORDS
      # From two on: "one" is a word like any other.
      NUMBER = WORD.call(<<~'WORDS')
        zero|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|\p{L}+teen|(?:twen|thir|for|fif|six|seven|eigh|nine)ty|hundreds?|thousands?|
        dozens?|
        нул\p{L}*|дв(?:а|і|ох|ома|оє)|три|трьо(?:х|ма)|троє|чотир\p{L}+|п['’ʼ]ят\p{L}+|шіст\p{L}+|шест\p{L}+|
        сім(?:ох|ома|десят\p{L}*|сот)?(?!['’ʼ])|вісім\p{L}*|восьм\p{L}+|дев['’ʼ]ят\p{L}*|десят\p{L}*|\p{L}+дцят\p{L}*|сорок\p{L}*|сто|двіст\p{L}*|тисяч\p{L}*|
        ноль|две|двух|двумя|тр[её]х|тремя|четыр\p{L}+|пят\p{L}+|семь\p{L}*|восем\p{L}*|девят\p{L}*|\p{L}+дцат\p{L}*|двести|тысяч\p{L}*|полтор\p{L}*
      WORDS
      # In a language that the AI has called by the name of another one: letters
      # that none of them has, and what "free" and "gift" are called next door.
      FOREIGN = Regexp.union(/[\p{Latin}&&[^A-Za-z]]|[^\p{Latin}\p{Cyrillic}\p{Common}\p{Inherited}]/,
                             WORD.call('(?:gratis|gratuit|kostenlos|umsonst|geschenk|rabat|darmo|zdarma|sleva|regalo)\p{L}*'))
      # Two alphabets in one word, "frее", a word in pieces, "f r e e", or drawn
      # out, "freeee".
      DISGUISED = /\p{Latin}\p{Cyrillic}|\p{Cyrillic}\p{Latin}|(?<!\p{L})\p{L}(?:[\p{P}\p{S}\s]{1,2}\p{L}(?!\p{L})){3}|(?<same>\p{L})\k<same>{2}/i
      DOUBTFUL = Regexp.union(/[\p{N}%‰]/, MONEY, REDUCED, NUMBER, FOREIGN, DISGUISED)

      HOUR = /(?<![\d.:])(?:[01]?\d|2[0-3]):[0-5]\d(?![.:]?\d)/
      AMOUNT = /(?<![[:alnum:].,])#{AiText::AMOUNT}(?![[:alnum:]])/
      SIZE = '(?:sizes?|розмір\p{L}*|размер\p{L}*)'
      AND = '\s?(?:[,/–-]|(?<=\s)(?:and|or|і|й|та|або|и|или)(?=\s))\s?'
      # "in 42", "42 is": of a size, also in a sentence with a price.
      SAID_OF = '(?:is|are|є|есть|in\sstock|available|[ву]\sнаявності|в\sналичии)'

      module_function

      # `facts`: PostFacts. With none it says whether the text needs no word of
      # the store at all.
      def sure?(text, facts, language)
        return false unless LANGUAGES.include?(language.to_s.downcase[/\A[a-z]+/])

        text = AiText.words(text)
        AiText.true_to?(facts, text) && StockClaim.right?(text, facts, widely: true) == true && !without_known(text, facts).match?(DOUBTFUL)
      end

      # What is left of the text without what is known to be so.
      def without_known(text, facts)
        title = facts.product && facts.product[:title].to_s
        text = text.gsub(/(?<![[:alnum:]])#{Regexp.escape(title)}(?![[:alnum:]])/i, ' ') if title.present?
        text = text.gsub(PublicText::DATE, ' ').gsub(HOUR, ' ')
        [AiText::MONEY, AMOUNT].each { |amount| text = text.gsub(amount) { |found| AiText.price?(Regexp.last_match, facts) ? ' price ' : found } }
        without_values(text, facts)
      end

      def without_values(text, facts)
        return text if facts.values.empty?

        value = "(?<![[:alnum:]])(?:#{facts.values.sort_by { |one| -one.length }.map { |one| WordForms.of(one) }.join('|')})(?![[:alnum:]])"
        text = text.gsub(/(?<!\p{L})#{SIZE}\s?:?\s?#{value}(?:#{AND}#{value})*|#{value}\s#{SIZE}(?!\p{L})/i, ' ')
        text.split(StockClaim::BREAK).map do |part|
          next part.gsub(/(?<=\sin\s|\sthe\s)#{value}|#{value}(?=\s#{SAID_OF}(?!\p{L}))/i, ' ') if part.match?(PRICED)

          part.gsub(/(?<price>(?<!\p{L})#{FOR}\s)?#{value}/i) { |found| Regexp.last_match[:price] ? found : ' ' }
        end.join(' ')
      end
      private_class_method :without_known, :without_values
    end
  end
end
