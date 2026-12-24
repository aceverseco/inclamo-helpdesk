# frozen_string_literal: true

module Inclamo
  module Meta
    # Whether a text may stand under a post, where everyone reads it
    # (capability meta-comment-actions): no variable that would be filled in
    # from the store's private data, no email address or phone, no number of
    # an order. Web links and @names are public and stay. A person wrote the
    # text, so prices, sizes, dates and years have to pass.
    module PublicText
      # Characters, as Meta takes them.
      LIMITS = { 'facebook' => 8000, 'instagram' => 2200 }.freeze

      VARIABLE = /\{\{|\}\}|\{%|%\}/

      # Marks without a width, which would split an address for the patterns only.
      INVISIBLE = /[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/
      # The digits of the scripts that have their own.
      DIGITS = %w[٠-٩ ۰-۹ ०-९].freeze
      # The dashes of a word processor, where they stand between digits.
      DASH = /(?<=[\d)])(\s?)[\u2010-\u2015\u2212](?=\s?\(?\d)/
      # "N 10045", as keyboards without the sign have it.
      NUMBER_SIGN = /(?<![[:alnum:]])N\s(?=\d)/
      # Where people have mailboxes and nobody has an @name: "anna @gmail.com".
      MAILBOXES = '(?:(?:g(?:oogle)?mail|hotmail|outlook|live|icloud|yahoo|protonmail|yandex)\.com|proton\.me|(?:ukr|bigmir)\.net|' \
                  '(?:i|meta|yandex)\.ua|(?:mail|yandex|ya)\.ru)(?![[:alnum:]_])'
      # "name (at) example (dot) com", "name собака example.com"
      SPELLED = {
        /\s*[(\[{]\s*(?:at|@)\s*[)\]}]\s*/i => '@', /\s*[(\[{]\s*(?:dot|\.)\s*[)\]}]\s*/i => '.',
        /\s{0,3}@\s{0,3}(?=#{MAILBOXES})/i => '@', /\s{1,3}(?:собака|собачка|равлик)\s{1,3}(?=[[:alnum:]-]+\.\p{L}{2})/i => '@'
      }.freeze

      EMAIL = /(?<![[:alnum:]_.+-])[[:alnum:]_.+-]+(?<!\.)@[[:alnum:]-]+(?:\.[[:alnum:]-]+)+/
      LINK = %r{(?:https?://|\bwww\.)[^\s<>()\[\]{}"']+|(?<![[:alnum:]@.-])(?:[[:alnum:]-]+\.)+\p{L}{2,}/[^\s<>()\[\]{}"']*}i
      HANDLE = /(?<![[:alnum:]_@.])@[[:alnum:]_][[:alnum:]_.]*/

      # Codes are written in capitals: "try" is a word.
      CURRENCY = '\p{Sc}|(?-i:EUR|USD|GBP|UAH|PLN|CZK|HUF|RON|SEK|DKK|NOK|CHF|TRY|CAD|AUD|JPY|IDR|VND|KZT)(?![[:alnum:]])|' \
                 '(?:euros?|dollars?|pounds?|uah|грн|грив\p{L}*|руб\p{L}*|євро|евро|дол\p{L}*|zł|kč)(?![[:alnum:]])'
      # "м. Київ" and "г. Москва" are towns, not metres and grams.
      TOWN = '\.?\s?(?-i:\p{Lu})'
      METRES = "(?:m|м)(?![[:alnum:]])(?!#{TOWN})".freeze
      MEASURE = "(?:mm|cm|km|g|kg|ml|l|мм|см|км|гр|кг|мл|л)(?![[:alnum:]])|г(?![[:alnum:]])(?!#{TOWN})".freeze
      PIECES = '(?:pcs|pieces?|items|units|pairs?|grit|шт(?:ук\p{L}{0,2})?|пар(?:а|и|у|ы)?)(?!\p{L})'
      PERIOD = '(?:people|days?|люд(?:ей|и|ям)|чел(?:овек\p{L}?)?|дн(?:і|ів|я|ей)|годин\p{L}?)(?!\p{L})'
      # A number that counts or measures something, or is a year, and names no
      # order. Days, people and metres also follow the number of one: "10045
      # днів тому".
      QUANTITY = "(?:\\d+\\s?(?:[%+]|#{CURRENCY}|#{MEASURE}|#{PIECES}|[xх×]\\s?\\d{2})|" \
                 "\\d{3}\\s?(?:#{METRES}|#{PERIOD})|20\\d\\d\\s?(?:рок\\p{L}{1,2}|рік|р|год(?:а|у|ом|е|ы)?|г)(?!\\p{L}))".freeze

      # An amount in groups of three with its currency: "12 299 000 грн", but
      # not the rest of a longer number: "+48 512 345 678 грн".
      MONEY = '(?<![\d.,+])(?<!\d[ .-])[1-9]\d{0,2}(?:[ .,\']\d{3})+(?:[.,]\d{1,2})?(?![.,]?\d)'
      AMOUNT = /\p{Sc}\s?#{MONEY}|#{MONEY}(?=\s?(?:#{CURRENCY}))/i
      DAY = '(?:0?[1-9]|[12]\d|3[01])'
      MONTH = '(?:0?[1-9]|1[0-2])'
      DATED = "(?:#{DAY}(?:\\.#{MONTH}\\.|/#{MONTH}/|-#{MONTH}-)(?:20)?\\d{2}|20\\d{2}-[01]\\d-[0-3]\\d)".freeze
      # One, or from one to another: "25.12-15.01.2027".
      DATE = %r{(?<![\d./-])(?:(?:#{DATED}|#{DAY}[./]#{MONTH})\s?-\s?)?#{DATED}(?![./-]?\d)}
      TIME = /(?<![\d.])(?:[01]?\d|2[0-3])[.:][0-5]\d(?![.:]?\d)/
      COLOUR = /(?<!\p{L})(?:colou?r|цвет|колір|hex)\p{L}*[\s:]*#\h{3,8}(?![[:alnum:]])/i
      # Numbers whose word says what they are: of shades or a post office, of
      # goods, and the sides of something.
      LABELLED = /(?<!\p{L})(?:(?:shade|tone|colou?r|model|branch|locker|тон|відтін|оттен|колір|кольор|цвет|модел|відділен|отделен|поштомат|
                               почтомат|постамат)\p{L}{0,4}[\s:.]*\#\s{0,2}\d{1,5}|(?:shop|store|магазин)\p{L}{0,3}[\s:.]*\#\s{0,2}\d{1,3})
                  (?:(?:,\s?|\s(?:and|or|та|і|и|або|или)\s)\#\s{0,2}\d{1,3})*(?![[:alnum:]])/ix
      ARTICLE = /(?<!\p{L})(?:sku|ean|upc|gtin|isbn|barcode|(?:product|item)\s(?:code|number)|арт(?:икул\p{L}{0,3})?|штрих-?код\p{L}{0,3}|
                              код\p{L}{0,3}\sтовар\p{L}{0,3})[\s.:\#]*\d[\d-]{2,15}(?![[:alnum:]])/ix
      SIDES = /(?<!\p{L})(?:sizes?|dimensions?|розмір|размер|габарит)\p{L}{0,4}[\s:]*[1-9]\d{1,3}(?:\s[1-9]\d{1,3}){2}(?![[:alnum:]]|[\s.-]\d)/i

      ORDER = 'orders?|замовлен(?:ь|н(?:я|і|ю|ям|ями|ях))|заказ(?:а|у|ом|е|ы|ов|ам|ами|ах)?'
      # No particular order: "made to order", "minimum order 100", "під замовлення 100".
      ANY_ORDER = /(?<!\p{L})(?:(?:made\sto|min(?:imum|\.)?|мінімальн\p{L}{1,3}(?:\sсум\p{L}{1,2})?|минимальн\p{L}{1,3}(?:\sсумм\p{L}{1,2})?)
                               \s(?:#{ORDER})|(?:на|під|под)\s(?:#{ORDER})(?=\s\d{1,3}(?!\d)))(?!\p{L})/ix
      HARMLESS = Regexp.union(LINK, HANDLE, AMOUNT, DATE, TIME, COLOUR, LABELLED, ARTICLE, SIDES, ANY_ORDER)

      # Nine digits and more in one number, however they are spaced.
      NUMBER = %r{(?<![[:alnum:].,/-])\+?\(?\d(?:[\s().-]{0,2}\d){8,14}(?![[:alnum:]])}
      # The same after a plus or a nought, whatever stands between the digits.
      DIALLED = %r{(?<![[:alnum:].,/-])(?:\+\s?\(?\d|\(?0\d)(?:[\s().,/-]{0,3}\d){7,13}(?![[:alnum:]])}
      # Seven digits after a word that says what they are: "call 555-1234".
      CALLED = /(?<!\p{L})(?:call|phone|telephone|tel|sms|whatsapp|viber|telegram|mobile|
                             (?:по|за|под|пере)?д?звон\p{L}*|телефон\p{L}*|тел|вайбер|телеграм)
                (?:[\s.:,–—-]+\p{L}{1,9}){0,3}[\s.:,–—-]*\(?\d(?:[\s().-]{0,2}\d){6,}/ix
      # The sides that a measure may follow, and the end of a phone, which none may.
      MEASURED = /\A[1-9]\d{0,3}(?:\.\d{1,2})?(?:[\s-][1-9]\d{0,3}(?:\.\d{1,2})?)+\z/
      PAIRS = /(?<!\d)\d{3}[\s.-]\d{2}[\s.-]\d{2}\z/
      # "120000-250000", "10 000-12 000"
      AMOUNTS = /\A([1-9]\d{3,6}|[1-9]\d{0,2}(?:[ .]\d{3})+)-([1-9]\d{3,6}|[1-9]\d{0,2}(?:[ .]\d{3})+)\z/
      AMOUNT_OF = /\A\s?(?:#{CURRENCY})/i
      MEASURE_OF = /\A\s?(?:#{MEASURE}|#{METRES})/i

      # "order with the number", "замовлення під номером"
      LINKED = '(?:\s+(?:is|was|has|with|under|the|під|за|має|под|имеет|с|із))*'
      NUMBERED = '\s*(?:numbers?|num|no|nr|id|code|ref(?:erence)?|номер\p{L}*)(?!\p{L})'
      ORDER_NUMBER = /(?<!\p{L})(?:#{ORDER})(?!\p{L})(?:#{LINKED}#{NUMBERED})?(?:[\s.:,(–—-]*(?:is|was|це|это)(?!\p{L}))?[\s.:,(#–—-]*
                      (?-i:[A-Z]{1,4})?-?(?!#{QUANTITY})\d{3,}/ix
      # "#1004", "#EN-1004", "№ 1004"; "#2026", "#ss2026" and "#SALE2026" are tags.
      SIGNED_NUMBER = /#(?!20[23]\d(?![[:alnum:]]))\s{0,2}(?![A-Z]+20\d\d(?!\d))(?:[A-Z]{1,4}-?)?(?!\d+\s?(?:%|(?i:grit)))(?>\d{3,})(?![[:alpha:]_])/

      module_function

      # Why the text cannot be published, or nil: :empty, :too_long,
      # :variables, :contact_details, :order. Whoever asks logs no text.
      def problem(text, limit:)
        text = text.to_s.strip
        return :empty if text.empty?
        return :too_long if text.length > limit

        private_part(plain(text))
      end

      def private_part(text)
        return :variables if text.match?(VARIABLE)
        return :contact_details if text.match?(EMAIL)

        text = text.gsub(HARMLESS, ' | ')
        return :contact_details if phone?(text)

        :order if text.match?(ORDER_NUMBER) || text.match?(SIGNED_NUMBER)
      end

      # As it will be read: full-width letters, look-alike signs and other
      # digits become the plain ones.
      def plain(text)
        text = text.gsub('№', '# ').unicode_normalize(:nfkc).gsub(INVISIBLE, '').tr(DIGITS.join, '0-9' * DIGITS.size)
        SPELLED.reduce(text.gsub(DASH, '\1-').gsub(NUMBER_SIGN, '# ')) { |plain, (spelled, sign)| plain.gsub(spelled, sign) }
      end

      def phone?(text)
        text.match?(CALLED) || [NUMBER, DIALLED].any? { |pattern| text.to_enum(:scan, pattern).any? { !figures?(Regexp.last_match) } }
      end

      def figures?(found)
        row?(found[0]) || range?(found[0]) || quantity?(found[0], found.post_match)
      end

      # A plus and a nought begin a phone, whatever follows it.
      def quantity?(number, rest)
        return false if number.start_with?('+', '(', '0') || number.match?(PAIRS)

        rest.match?(AMOUNT_OF) || (rest.match?(MEASURE_OF) && number.match?(MEASURED))
      end

      # Two amounts that end as prices do.
      def range?(number)
        from, to = number.match(AMOUNTS)&.captures&.map { |amount| amount.delete(' .').to_i }
        !to.nil? && from < to && ([from % 100, to % 100] - [0, 50, 90, 95, 99]).empty?
      end

      # Sizes, prices or years in a row, which only grow or only fall:
      # "38 38.5 39 40", "98-104-110-116", "1299 1499 1699".
      def row?(number)
        values = number.split(/[\s-]+/)
        return false unless values.size > 2 && values.all? { |value| value.match?(/\A(?:0|[1-9]\d{0,3})(?:[.,]\d{1,2})?\z/) }

        values = values.map { |value| value.tr(',', '.').to_f }
        [values.sort, values.sort.reverse].include?(values) && (values.size > 3 || like_sizes_or_prices?(values))
      end

      def like_sizes_or_prices?(values)
        values.max < 200 || values.min >= 1000 || values.all? { |value| (value % 5).zero? || value % 10 == 9 }
      end
      private_class_method :private_part, :plain, :phone?, :figures?, :quantity?, :range?, :row?, :like_sizes_or_prices?
    end
  end
end
