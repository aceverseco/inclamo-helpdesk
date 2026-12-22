# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What a text that began as the agent's may not hold (capability
      # social-comments): a web address, a contact of anybody, an order's number.
      # Asked of what the agent proposes and of a draft a person edited. The
      # product's link is built by code and added after this check
      # (ProductOffer).
      #
      # It would rather refuse a harmless text than let one through: the agent
      # writes another, and a person may always type a reply of their own.
      module Guard
        LINK = 'link_in_text'
        CONTACT = 'contact_in_text'
        ORDER_NUMBER = 'order_number_in_text'

        PATTERNS = Inclamo::TiktokShop::Text
        # Marks without a width, which would split an address for the patterns only.
        INVISIBLE = /[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\uFEFF]/
        # "name (at) example (dot) com"
        SPELLED = { /\s*[(\[{]\s*at\s*[)\]}]\s*/i => '@', /\s*[(\[{]\s*dot\s*[)\]}]\s*/i => '.' }.freeze

        # An account on a social network or in a messenger.
        HANDLE = /(?<![\w@.])@[[:alnum:]_][\w.]+/
        # Nine digits and more in one number, however they are spaced: longer than
        # a price or a size.
        LONG_NUMBER = %r{(?<![[:alnum:].,/-])\+?\(?\d(?:[\s().-]{0,2}\d){8,14}(?![[:alnum:]])}
        CONTACTS = [PATTERNS::EMAIL, PATTERNS::CONTACT_LINK, PATTERNS::PHONE, HANDLE, LONG_NUMBER].freeze
        LINKS = [PATTERNS::URL, PATTERNS::BARE_DOMAIN, PATTERNS::IP_ADDRESS].freeze

        # An order in the languages of the stores, before a number of three digits
        # and more: "order 12345", "Bestellnummer: DE-1001".
        ORDER_WORDS = %w[
          orders? bestell(?:ung|nummer) commande pedido encomenda ordine zamówieni\p{L}+ comand\p{L}+ objednávk\p{L}+ rendelés\p{L}* siparişi?
          order(?:n(?:umme)?r|nummer)? beställning\p{L}* tilaus\p{L}* замовленн\p{L}+ заказ\p{L}* поръчк\p{L}+
        ].freeze
        ORDER = /(?<!\p{L})(?:#{ORDER_WORDS.join('|')})(?:\s*(?:number|numbers|no|nr|num|n°|номер\p{L}*|numer|numéro|número|numero))?[\s.:#№-]*[A-Z]{0,4}-?\d{3,}/i
        NUMBER_SIGN = /[#№]\s?[A-Z]{0,4}-?\d{3,}/i

        module_function

        # Why the text cannot be published, or nil.
        def refusal(text)
          text = plain(text)
          return CONTACT if CONTACTS.any? { |pattern| pattern.match?(text) }
          return LINK if LINKS.any? { |pattern| pattern.match?(text) }

          ORDER_NUMBER if ORDER.match?(text) || NUMBER_SIGN.match?(text)
        end

        # Full-width letters and look-alike signs become the plain ones.
        def plain(text)
          SPELLED.reduce(text.to_s.unicode_normalize(:nfkc).gsub(INVISIBLE, '')) { |plain, (spelled, sign)| plain.gsub(spelled, sign) }
        end
        private_class_method :plain
      end
    end
  end
end
