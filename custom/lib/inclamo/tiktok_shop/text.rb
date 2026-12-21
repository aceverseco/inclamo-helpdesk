# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # A reply made fit for TikTok Shop's TEXT messages: plain text without
    # hyperlinks, at most 2,000 characters each (Send Message; Customer Service
    # API overview, "Hyperlinks: Not supported"). Markdown is taken out and its
    # words kept; web addresses, bare domains and email addresses are removed,
    # the text of a markdown link stays. A long text is split between
    # sentences, then between words only when one sentence alone is too long,
    # and inside a word only when one word is.
    #
    # Length is counted in UTF-16 code units, which is never less than the
    # number of characters however TikTok counts them.
    module Text
      # Common top-level domains; a bare "name.tld" is taken for an address
      # only with one of these, written in lower case, so that "e.g." or
      # "Thanks.See you" stay.
      TOP_LEVEL_DOMAINS = %w[
        com net org info biz io co app shop store online site website link page me ly gl gg tv to cc ai dev xyz
        uk de fr it es nl be at ch pl pt ie se no dk fi cz sk hu ro bg gr ua eu us ca au nz jp cn kr in br mx ru tr
      ].freeze

      # An address ends before the punctuation that follows it in a sentence.
      ADDRESS_TAIL = %q{[^\s<>()\[\]{}"']*[^\s<>()\[\]{}"'.,;:!?]}
      URL = %r{(?:\b(?:https?|ftp)://|\bwww\.)#{ADDRESS_TAIL}}i
      EMAIL = /\b[\w.+-]+@[\w-]+(?:\.[\w-]+)+\b/
      BARE_DOMAIN = %r{(?<![\w@./-])(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+(?:#{TOP_LEVEL_DOMAINS.join('|')})\b(?:/(?:#{ADDRESS_TAIL})?)?}
      # A sentence ends with . ! ? or … (and any closing quote or bracket)
      # before a space or the end, or at a line break.
      PIECE = /.*?(?:[.!?…]+["'”’»)\]]*(?:[ \t]+|(?=\n)|\z)|\n+|\z)/m

      module_function

      # Plain text for TikTok, without markdown or links.
      def plain(text)
        out = text.to_s.dup
        out = strip_markdown(out)
        out = out.gsub(URL, '').gsub(EMAIL, '').gsub(BARE_DOMAIN, '')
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
