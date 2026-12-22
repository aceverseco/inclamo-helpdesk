# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # A reply made fit for TikTok Shop's TEXT messages: plain text without
    # hyperlinks, at most 2,000 characters each (Send Message; Customer Service
    # API overview, "Hyperlinks: Not supported"). Markdown is taken out and its
    # words kept; web addresses, bare domains, IP addresses, email addresses,
    # contact links (tel:, whatsapp: and the like) and phone numbers are
    # removed, as TikTok Shop's rules forbid sending buyers off TikTok; the
    # text of a markdown link stays. A long text is split between sentences,
    # then between words only when one sentence alone is too long, and inside
    # a word only when one word is.
    #
    # Length is counted in UTF-16 code units, which is never less than the
    # number of characters however TikTok counts them.
    module Text
      # Common top-level domains; a bare "name.tld" is taken for an address
      # with one of these written in lower case, so that "e.g." or
      # "Thanks.See you" stay.
      TOP_LEVEL_DOMAINS = %w[
        com net org info biz io co app shop store online site website link page me ly gl gg tv to cc ai dev xyz
        club top vip live life world today space tech pro fun icu buzz cloud
        uk de fr it es nl be at ch pl pt ie se no dk fi cz sk hu ro bg gr ua eu us ca au nz jp cn kr in br mx ru tr
      ].freeze
      # Those that are no everyday word: an address in any case ("Example.Com").
      DISTINCT_TOP_LEVEL_DOMAINS = %w[com net org info biz shop store online site website xyz club top vip uk].freeze

      # An address ends before the punctuation that follows it in a sentence.
      ADDRESS_TAIL = %q{[^\s<>()\[\]{}"']*[^\s<>()\[\]{}"'.,;:!?]}
      URL = %r{(?:\b[a-z][a-z0-9+.-]{1,31}://|\bwww\.)#{ADDRESS_TAIL}}i
      # Links that open a call or a messenger, which TikTok forbids as much as a web address.
      CONTACT_LINK = /\b(?:tel|sms|mailto|whatsapp|viber|skype|tg|callto|facetime):#{ADDRESS_TAIL}/i
      EMAIL = /\b[\w.+-]+@[\w-]+(?:\.[\w-]+)+\b/
      LABEL = '[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?'
      # The full stop, and the ideographic and full-width ones that stand in for it.
      DOT = '[.\u3002\uFF0E\uFF61]'
      ADDRESS_PATH = "(?:/(?:#{ADDRESS_TAIL})?)?".freeze
      BEFORE_ADDRESS = '(?<![\w@./-])'
      BARE_DOMAIN = Regexp.union(
        # name.com, shop.example.co.uk
        /#{BEFORE_ADDRESS}(?:#{LABEL}#{DOT})+(?:#{TOP_LEVEL_DOMAINS.join('|')})\b#{ADDRESS_PATH}/,
        # EXAMPLE.COM, Example-Store.Com
        /#{BEFORE_ADDRESS}(?:#{LABEL}#{DOT})+(?i:#{DISTINCT_TOP_LEVEL_DOMAINS.join('|')})\b#{ADDRESS_PATH}/,
        # example-store.anything, shop24.VIP: a name with a hyphen or a digit
        /#{BEFORE_ADDRESS}(?:#{LABEL}#{DOT})*(?=[A-Za-z0-9-]*[A-Za-z])(?=[A-Za-z0-9-]*[-0-9])#{LABEL}#{DOT}(?:[a-z]{2,24}|[A-Z]{2,24})\b#{ADDRESS_PATH}/,
        # any name.tld followed by a path
        %r{#{BEFORE_ADDRESS}(?:#{LABEL}#{DOT})+[A-Za-z]{2,24}/(?:#{ADDRESS_TAIL})?}
      )
      IP_ADDRESS = %r{(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?!\d)(?::\d{1,5})?(?:/(?:#{ADDRESS_TAIL})?)?}
      # Phone numbers: international (+44 20 7946 0000), national with a
      # leading 0 and at least one space, dot or dash (020 7946 0000,
      # 07946 000000), and North American ((555) 010-0000, 555-010-0000).
      # An order number or a tracking number has neither.
      PHONE = Regexp.union(
        /(?<![\w+])\+\s?\d(?:[\s().-]{0,2}\d){6,14}(?!\w)/,
        /(?<![\w.+-])(?:\(0\d{1,4}\)|0\d{1,4})[\s.-]\d{3,4}[\s.-]?\d{3,4}(?!\w)/,
        /(?<![\w.+-])(?:\(\d{3}\)\s?|\d{3}[.-])\d{3}[.-]\d{4}(?!\w)/
      )
      # A sentence ends with . ! ? or … (and any closing quote or bracket)
      # before a space or the end, or at a line break.
      PIECE = /.*?(?:[.!?…]+["'”’»)\]]*(?:[ \t]+|(?=\n)|\z)|\n+|\z)/m

      module_function

      # Plain text for TikTok, without markdown or links.
      def plain(text)
        out = text.to_s.dup
        out = strip_markdown(out)
        out = out.gsub(URL, '').gsub(CONTACT_LINK, '').gsub(EMAIL, '').gsub(BARE_DOMAIN, '').gsub(IP_ADDRESS, '').gsub(PHONE, '')
        tidy(out)
      end

      # `plain` cut into messages of at most `limit` characters; never an empty one.
      def messages(text, limit: TEXT_LIMIT)
        split(plain(text), limit: limit)
      end

      def split(text, limit: TEXT_LIMIT)
        chunks = []
        current = +''
        pieces(text).each do |piece|
          if length(current + piece) <= limit
            current << piece
            next
          end
          chunks << current
          current = +''
          if length(piece) <= limit
            current << piece
          else
            words = by_words(piece, limit)
            current = words.pop.to_s
            chunks.concat(words)
          end
        end
        chunks << current
        chunks.map(&:strip).reject(&:empty?)
      end

      def length(text)
        text.encode(Encoding::UTF_16LE).bytesize / 2
      end

      def pieces(text)
        text.scan(PIECE).reject(&:empty?)
      end

      # One sentence too long for a message: whole words, and a word cut only
      # when it alone is longer than a message.
      def by_words(sentence, limit)
        chunks = []
        current = +''
        sentence.scan(/\S+\s*/).each do |word|
          if length(current + word) <= limit
            current << word
            next
          end
          chunks << current unless current.strip.empty?
          current = +''
          if length(word) <= limit
            current << word
          else
            parts = by_characters(word, limit)
            current = parts.pop
            chunks.concat(parts)
          end
        end
        chunks << current
        chunks
      end

      def by_characters(word, limit)
        parts = [+'']
        word.each_char do |char|
          parts << +'' if length(parts.last + char) > limit
          parts.last << char
        end
        parts
      end

      def strip_markdown(text)
        text
          .gsub(/^[ \t]*(?:```|~~~)[^\n]*\n?/, '')                 # code fences, their content kept
          .gsub(/!\[([^\]]*)\]\([^)]*\)/, '\1')                  # images: their description
          .gsub(/\[([^\]]+)\]\([^)]*\)/, '\1')                   # links: their text
          .gsub(%r{<(?:https?|mailto):[^>\s]*>}i, '')            # autolinks
          .gsub(/`([^`\n]+)`/, '\1')                             # inline code
          .gsub(/(\*\*|__)(?=\S)(.+?)(?<=\S)\1/m, '\2')          # bold
          .gsub(/(?<![\w*])\*(?=\S)([^*\n]+?)(?<=\S)\*(?![\w*])/, '\1')  # italic with *
          .gsub(/(?<![\w_])_(?=\S)([^_\n]+?)(?<=\S)_(?![\w_])/, '\1')    # italic with _
          .gsub(/~~(?=\S)(.+?)(?<=\S)~~/, '\1')                  # strikethrough
          .gsub(/^[ \t]{0,3}\#{1,6}[ \t]+/, '')                  # headings
          .gsub(/^[ \t]{0,3}>[ \t]?/, '')                        # quotes
          .gsub(/^[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*$/, '')     # rules
          .gsub(/^([ \t]*)[*+][ \t]+/, '\1- ')                   # bullets as plain dashes
      end

      # What the removals leave behind: doubled spaces, a space before
      # punctuation, empty brackets, runs of blank lines.
      def tidy(text)
        text
          .gsub(/\r\n?/, "\n")
          .gsub(/\(\s*\)|\[\s*\]|<\s*>/, '')
          .gsub(/[ \t]+([.,!?;:])/, '\1')
          .gsub(/[ \t]{2,}/, ' ')
          .gsub(/[ \t]+$/, '')
          .gsub(/\n{3,}/, "\n\n")
          .strip
      end
    end
  end
end
