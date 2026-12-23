# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What a text that began as the agent's may not hold (capability
      # social-comments): a web address, a contact of anybody, an order's number.
      # Asked of what the agent proposes and of a draft a person edited, as it will
      # be read (PlainText): markdown inside an address hides it from no reader.
      # The product's link is built by code and added after this check
      # (ProductOffer).
      #
      # It would rather refuse a harmless text than let one through: the agent
      # writes another, and a person may always type a reply of their own.
      module Guard
        LINK = 'link_in_text'
        CONTACT = 'contact_in_text'
        ORDER_NUMBER = 'order_number_in_text'

        PATTERNS = Inclamo::TiktokShop::Text

        # --- how a text is read --------------------------------------------------

        # Marks without a width, which would split an address for the patterns only.
        INVISIBLE = /[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/
        # The digits of the scripts that have their own.
        DIGITS = %w[٠-٩ ۰-۹ ०-९ ০-৯ ੦-੯ ૦-૯ ௦-௯ ౦-౯ ೦-೯ ൦-൯ ๐-๙ ໐-໙ ၀-၉ ០-៩].freeze
        # The ends of an address that are no word after "dot" or a space.
        ENDINGS = 'com|net|org|info|biz|eu|uk|de|fr|es|pl|ua|cz|sk|hu|ro|bg|gr|nl|ch|dk|se|fi|ca|au'
        # "name (at) example (dot) com", "example[.]com", "example dot com", "example . com"
        SPELLED = {
          /\s*[(\[{]\s*(?:at|@)\s*[)\]}]\s*/i => '@', /\s*[(\[{]\s*(?:dot|\.)\s*[)\]}]\s*/i => '.', /\s+dot\s+(?=(?:#{ENDINGS})(?![[:alnum:]]))/i => '.',
          /\s+\.\s*(?=(?:#{ENDINGS})(?![[:alnum:]]))/ => '.'
        }.freeze

        # --- what looks like one and is none -------------------------------------

        # Codes are written in capitals: "try" is a word.
        CURRENCY = '\p{Sc}|(?-i:EUR|USD|GBP|UAH|PLN|CZK|HUF|RON|BGN|SEK|DKK|NOK|CHF|TRY|AED|SAR|ILS|CAD|AUD|NZD|JPY|CNY|KRW|INR|IDR|VND|THB|MYR|SGD|PHP|MXN|BRL|ZAR|' \
                   'RSD|MDL|GEL|KZT)(?![[:alnum:]])|(?:грн|руб|лв|тг|zł|kr|kč|ft|lei|din)(?![[:alnum:]])'.freeze
        # An amount in groups of three, and its currency beside it: "129.000.000 IDR".
        MONEY = '(?<![\d.,])[1-9]\d{0,2}(?:[ .,\']\d{3})+(?:[.,]\d{1,2})?(?![.,]?\d)'
        AMOUNT = /(?:\p{Sc})\s?#{MONEY}|#{MONEY}(?=\s?(?:#{CURRENCY}))/i
        # A day in digits, which may have a time after it: "12.12.2026 10:30".
        DATE = %r{(?<![\d./-])(?:(?:0?[1-9]|[12]\d|3[01])(?:\.(?:0?[1-9]|1[0-2])\.|/(?:0?[1-9]|1[0-2])/|-(?:0?[1-9]|1[0-2])-)(?:20)?\d{2}|20\d{2}-[01]\d-[0-3]\d)(?![./-]?\d)}
        COLOUR = /(?<!\p{L})(?:colou?r|farbe|couleur|kolor|цвет|колір|hex)\p{L}*[\s:]*#\h{3,8}(?![[:alnum:]])/i
        HARMLESS = Regexp.union(AMOUNT, DATE, COLOUR)
        # What a number counts or measures: no order has it after its number.
        COUNTED = "(?!\\s?(?:[%+]|#{CURRENCY}|(?:pcs|pieces?|items|units|bottles|copies|grit|ml|cl|l|g|gr|kg|mm|cm|m|km|w|lm|stück|stk|pièces|pezzi|piezas|unidades|" \
                  'peças|sztuk\p{L}*|szt|kusů|ks|db|buc|adet|шт\p{L}*|мл|л|г|кг|мм|см|м)(?![[:alnum:]])))'.freeze
        # A space forgotten after a price: "49.95.it is in stock".
        PRICE_END = /(?<=\d)\.(?=(?:in|it|is|at|to|me|be|no|so|us|my|do|am|as|by)\s)/i

        # --- contacts ------------------------------------------------------------

        # An account on a social network or in a messenger.
        HANDLE = /(?<![\w@.])@[[:alnum:]_][\w.]+/
        # Nine digits and more in one number, however they are spaced: longer than
        # a price or a size.
        LONG_NUMBER = %r{(?<![[:alnum:].,/-])\+?\(?\d(?:[\s().-]{0,2}\d){8,14}(?![[:alnum:]])}
        # The same with a plus or a nought in front, whatever stands between the digits.
        DIALLED = %r{(?<![[:alnum:].,/-])(?:\+\s?\(?\d|\(?0(?![.,]\d{1,2}(?!\d)))(?:[\s().,/-]{0,3}\d){8,14}(?![[:alnum:]])}
        # A shorter one after a word that says what it is: "call 555-1234".
        CALLED = /(?<!\p{L})(?:call|phone|telephone|tel|ring|text|sms|whatsapp|viber|fax|mobile|telefon\p{L}*|t[eé]l[eé](?:ph|f)on\p{L}*|anruf\p{L}*|appel\p{L}*|llam\p{L}*|
                  chiam\p{L}*|zadzwo\p{L}*|(?:по|за|под|пере)?д?звон\p{L}*|телефон\p{L}*|тел)
                  (?:[\s.:,-]+(?:us|me|on|at|now|number|no|nr|unter|al|au|за|по|номер\p{L}*)){0,3}[\s.:,]*\(?\d(?:[\s().,-]{0,2}\d){5,}/ix
        CONTACTS = [PATTERNS::EMAIL, PATTERNS::CONTACT_LINK, PATTERNS::PHONE, HANDLE, DIALLED, CALLED].freeze

        # --- addresses -----------------------------------------------------------

        LINKS = [PATTERNS::URL, PATTERNS::BARE_DOMAIN, PATTERNS::IP_ADDRESS].freeze
        # A name with an ending of any country or kind, "example.berlin" and
        # "приклад.укр": the list of public suffixes tells one from "e.g.".
        NAMED = %r{(?<![[:alnum:]_@./-])([[:alnum:]][[:alnum:].-]*)\.(\p{L}{2,24})(?![[:alnum:]_])}
        # Endings that begin a sentence whose space was forgotten ("Lamp.It is
        # new"), and an abbreviation ("Art.nr").
        WORDS = %w[in it is at to me be no so us my do am as by nr].freeze

        # --- the number of an order ----------------------------------------------

        # An order in the languages of the stores, before a number of three digits
        # and more: "order 12345", "Bestellnummer: DE-1001".
        ORDER_WORDS = %w[
          orders? bestell(?:ung|nummer) commande pedido encomenda ordine zamówieni\p{L}+ comand\p{L}+ objednávk\p{L}+ rendelés\p{L}* siparişi?
          order(?:n(?:umme)?r|nummer)? ordre(?:nummer)? beställning\p{L}* bestilling\p{L}* tilaus\p{L}* замовленн\p{L}+ заказ\p{L}* поръчк\p{L}+
          užsakym\p{L}* pasūtījum\p{L}* tellimus\p{L}* naročil\p{L}* narudžb\p{L}* παραγγελ\p{L}* (?:ال)?طلب\p{L}* הזמנה
        ].freeze
        # Languages that put no space before the word.
        UNSPACED = '订单|訂單|注文|주문'
        # What may stand between the word and the number: "order number is 12345".
        BETWEEN = %w[
          number numbers num no nr n° id code ref reference is are was has have with under the numer\p{L}* numéro número numero nummer lautet ist mit unter der die
          est es el è jest o con sous номер\p{L}* під за має з под имеет с رقم 号 號 编号 番号 번호
        ].freeze
        NUMBER = "[A-Z]{0,4}-?(?>\\d{3,})#{COUNTED}".freeze
        ORDER = /(?:(?<!\p{L})(?:#{ORDER_WORDS.join('|')})|#{UNSPACED})(?:[\s.:,(–—-]*(?:#{BETWEEN.join('|')})(?!\p{L})){0,4}[\s.:,(#–—-]*#{NUMBER}/i
        NUMBER_SIGN = /#\s?#{NUMBER}/i

        module_function

        # Why the text cannot be published, or nil.
        def refusal(text)
          text = plain(text)
          return CONTACT if CONTACTS.any? { |pattern| pattern.match?(text) } || text.scan(LONG_NUMBER).any? { |number| !row?(number) }
          return LINK if LINKS.any? { |pattern| pattern.match?(text) } || text.scan(NAMED).any? { |name, ending| address?(name, ending) }

          ORDER_NUMBER if ORDER.match?(text) || NUMBER_SIGN.match?(text)
        end

        # Full-width letters, look-alike signs and other digits become the plain
        # ones, and what is harmless goes.
        def plain(text)
          text = text.to_s.tr('№', '#').unicode_normalize(:nfkc).gsub(INVISIBLE, '').tr(DIGITS.join, '0-9' * DIGITS.size)
          text = SPELLED.reduce(text) { |plain, (spelled, sign)| plain.gsub(spelled, sign) }
          text.gsub(HARMLESS, ' | ').gsub(PRICE_END, '. ')
        end

        # Sizes or measures in a row, which grow: "38 39 40 41 42", "200 300 400".
        def row?(number)
          values = number.split(/[\s-]+/)
          return false unless values.size > 2 && values.all? { |value| value.match?(/\A[1-9]\d{1,3}\z/) }

          values = values.map(&:to_i)
          values.each_cons(2).all? { |one, other| one < other } && (values.last < 100 || values.all? { |value| (value % 5).zero? })
        end

        # Written as an address is, in one case or with both parts capitalised:
        # the word after a forgotten space differs ("stock.Free delivery").
        def address?(name, ending)
          own = name[/[^.]+\z/]
          return false unless own.to_s.length > 1 && own.match?(/\p{L}/) && PublicSuffix::List.default.find("x.#{ending.downcase}", default: nil)
          return false if WORDS.include?(ending.downcase) && ending != ending.upcase

          ending == ending.downcase || (ending == ending.upcase ? own == own.upcase : own.match?(/\A\p{Lu}/))
        end
        private_class_method :plain, :row?, :address?
      end
    end
  end
end
