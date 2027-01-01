# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The text of a reply as a marketplace takes it: plain, within the
    # platform's Rules, in parts no longer than it allows. Built on TikTok Shop's
    # Text, whose rules for markdown and addresses hold here too; what is added is
    # what Ukrainian sellers write: numbers without the plus (Numbers), domains in
    # Cyrillic letters, and signs a platform forbids.
    #
    # Length is counted in UTF-16 code units. No platform says how it counts, and
    # this is never less than the number of characters, so a part is within the
    # limit whichever way it is counted; an emoji counts as two or more.
    module Text
      # Signs that are no marks, held as private code points while the marks
      # around them are taken out.
      HELD = 0x10F000
      HELD_SIGNS = /[\u{10F021}-\u{10F07E}]/
      ESCAPED = /\\([!-\/:-@\[-`{-~])/
      # The composer writes one only before another line: at the end of a paragraph
      # a backslash is typed.
      LINE_BREAK = /\\(?=\r?\n(?![ \t]*\r?(?:\n|\z)))/
      # Two more backslashes the composer writes: before a line of dashes under a
      # line break, which would be a heading's, and before "![".
      COMPOSERS_ESCAPE = /(?<=\\\n)\\(?=(?:-+|=+)[ \t]*\\?$)|\\(?=!\[)/
      # A star somebody wrote with a backslash.
      WRITTEN_STAR = /(?<=\\)\*/
      # The signs of an address are no marks: ".../_new_/a*b". Those at its end
      # are, as in "**https://example.com**".
      MARKED_ADDRESS = %r{(?<![[:alnum:]])(?:[a-z][a-z0-9+.-]{1,31}://|www\.|(?:[[:alnum:]-]{1,63}\.){1,8}[a-z]{2,24}/)[^\s<>]*}i
      ITS_END = /[*_~]+[.,;:!?)\]"'»”]*\z/
      # Nor are the stars of a face ("*_*") and of a mask ("*.jpg", "*.*").
      FACE_OR_MASK = /(?<![[:alnum:]*])(?:\*[_^.]+\*(?![[:alnum:]*])|\*(?=\.[[:alnum:]]++(?!\*)))/
      # A bullet and a line across the page are markdown's.
      BULLET = /\A[ \t]*\*(?=[ \t])/
      PAGE_LINE = /\A[ \t]*([-*_])(?:[ \t]*\1){2,}[ \t]*\r?\n?\z/

      # What some write in place of markdown. Only the names of real tags, so
      # that "a < b" stays.
      TAG_BREAK = %r{<br\s*/?>|</(?:p|div|li|h[1-6]|tr)\s*>}i
      TAG = %r{</?(?:a|b|i|u|s|p|em|strong|del|ins|code|pre|span|div|ul|ol|li|h[1-6]|hr|img|table|thead|tbody|tr|td|th|blockquote)(?:\s[^<>]*)?/?>}i
      TARGET = '(?:https?://|mailto:|tel:)'
      LINK = /(?<![!\\])\[(?<label>[^\]\n]+)\]\(\s*<?(?<target>#{TARGET}[^)\s>]+)>?[^)\n]*\)/i
      TAG_LINK = %r{<a\s[^<>]*href=["'](?<target>#{TARGET}[^"'\s>]+)["'][^<>]*>(?<label>[^<>]*)</a>}i
      AUTOLINK = /<(?<label>)(?<target>#{TARGET}[^>\s]+)>/i
      CONTACT_SCHEME = /\A(?:mailto|tel):/i

      # The line between the head of a table and its rows, and a cell's border.
      TABLE_RULE = /\A[ \t]*\|?(?:[ \t]*:?-+:?[ \t]*\|)+(?:[ \t]*:?-+:?)?[ \t]*\z/
      BORDER = /[ \t]*\|[ \t]*/
      ENTITY = /&(?:#(?<number>\d{1,7})|#x(?<hex>\h{1,6})|(?<name>[a-z][a-z0-9]{1,31}));/i

      # --- addresses ------------------------------------------------------

      # TikTok Shop's, with an end to each part: a long text without spaces would
      # take minutes.
      EMAIL = /\b[\w.+-]{1,64}@[\w-]{1,63}(?:\.[\w-]{1,63})+\b/
      NAME = '[[:alnum:]](?:[[:alnum:]-]{0,61}[[:alnum:]])?'
      BEFORE_NAME = '(?<![[:alnum:]_@./-])'
      # магазин.укр, магазин.com.ua. The endings count in small letters and at the
      # end of the word only: "Дякую.Укр поштою" lacks a space and is no address.
      CYRILLIC_DOMAIN = %r{
        #{BEFORE_NAME}(?:#{NAME}\.)+(?:укр|ua|com|net|org|biz|shop|store|online|site|xyz|xn--[a-z0-9-]+)
        (?![[:alnum:]_-]|\.[[:alnum:]])(?:[/?\#](?:#{TiktokShop::Text::ADDRESS_TAIL})?)?
      }x

      # "manual-2.pdf" is the name of a file.
      FILE_NAME = %r{[\w-]{1,100}(?:\.[\w-]{1,100}){0,5}\.(?:pdf|jpe?g|png|gif|webp|heic|docx?|xlsx?|csv|txt|zip|rar|mp[34]|mov)(?![\w/-]|\.\w)}i

      # In the order they are tried at one place: an email before the domain in it.
      ADDRESS = /
        (?<link>#{TiktokShop::Text::URL})
        |(?<contact>#{Regexp.union(TiktokShop::Text::CONTACT_LINK, EMAIL)})
        |(?<contact>#{Numbers::PHONE})
        |(?<link>#{CYRILLIC_DOMAIN}|(?!#{FILE_NAME})#{TiktokShop::Text::BARE_DOMAIN}|#{TiktokShop::Text::IP_ADDRESS})
      /x

      # The most of a fragment that is shown.
      FRAGMENT = 60
      ROUNDS = 5

      module_function

      # The words of a person as they see them. The composer writes bold and
      # italic with stars and a line break with a backslash, and every other sign
      # as it was typed: what else looks like markdown is theirs.
      def as_written(text)
        written = text.to_s.gsub(COMPOSERS_ESCAPE, '').gsub(LINE_BREAK, '').gsub(WRITTEN_STAR) { |star| held(star) }
        release(Emphasis.remove(no_marks(written), '*')).strip
      end

      # Plain text without what the rules do not allow, for a text of the AI agent
      # or one nobody wrote for this buyer. Empty when nothing else was in it.
      def plain(text, rules)
        words = no_marks(hold(spelled_out(text.to_s, rules)).gsub(TAG_BREAK, "\n").gsub(TAG, ''))
        words = Emphasis.remove(without_tables(words), '*_')
        bare = without_entities(release(TiktokShop::Text.strip_markdown(own_signs(words))))
        fit = within(bare, rules)
        fit == bare ? bare.gsub(/[ \t]+$/, '').gsub(/\n{3,}/, "\n\n").strip : TiktokShop::Text.tidy(fit)
      end

      # The first piece of the text the platform does not allow, as it is
      # written, or nil. A long one is cut.
      def fragment(text, rules)
        address = forbidden_address(text, rules)
        sign = rules.forbidden.any? && text.match(signs(rules))
        first = [address, sign].select(&:itself).min_by { |found| found.begin(0) }
        shortened(first[0]) if first
      end

      # Messages of at most `limit` characters: cut between sentences, inside a
      # sentence only when it alone is longer, inside a word only when that is,
      # and never inside an emoji or another sign made of several characters.
      def split(text, limit)
        parts = pack(TiktokShop::Text.pieces(text), limit) do |sentence|
          pack(sentence.scan(/\s*\S+\s*/), limit) do |word|
            pack(word.grapheme_clusters, limit) { |sign| pack(sign.chars, limit) }
          end
        end
        parts.map(&:strip).reject(&:blank?)
      end

      def length(text)
        TiktokShop::Text.length(text)
      end

      # --- marks ----------------------------------------------------------

      def hold(text)
        text.gsub(LINE_BREAK, '').gsub(ESCAPED) { held(Regexp.last_match(1)) }
      end

      def held(sign)
        (HELD + sign.ord).chr(Encoding::UTF_8)
      end

      def release(text)
        text.gsub(HELD_SIGNS) { |sign| (sign.ord - HELD).chr(Encoding::UTF_8) }
      end

      def no_marks(text)
        in_addresses(text).gsub(FACE_OR_MASK) { |signs| signs.gsub(/[*_]/) { |sign| held(sign) } }
      end

      def in_addresses(text)
        text.gsub(MARKED_ADDRESS) do |address|
          marks = address[ITS_END].to_s
          "#{address.delete_suffix(marks).gsub(/[*_~]/) { |sign| held(sign) }}#{marks}"
        end
      end

      # What is left of the signs once the marks are out marks nothing.
      def own_signs(text)
        text.lines.map do |line|
          next line if line.match?(PAGE_LINE)

          bullet = line[BULLET].to_s
          bullet + line.delete_prefix(bullet).gsub(/[*_]/) { |sign| held(sign) }
        end.join
      end

      # A table as lines, its cells one after the other.
      def without_tables(text)
        lines = text.split("\n", -1)
        lines.each_index.select { |at| at.positive? && lines[at].match?(TABLE_RULE) && lines[at - 1].include?('|') }.each do |rule|
          rows = (rule + 1...lines.size).take_while { |at| lines[at].include?('|') }
          [rule - 1, *rows].each { |at| lines[at] = cells(lines[at]) }
          lines[rule] = nil
        end
        lines.compact.join("\n")
      end

      def cells(row)
        row.strip.delete_prefix('|').delete_suffix('|').split(BORDER).map(&:strip).reject(&:empty?).join(' – ')
      end

      # "M&amp;S", and a space of its own kind as the usual one.
      def without_entities(text)
        text.gsub(ENTITY) { |entity| sign_of(Regexp.last_match) || entity }
      end

      def sign_of(entity)
        code = entity[:number]&.to_i || entity[:hex]&.hex || Nokogiri::HTML4::NamedCharacters[entity[:name]]
        sign = [code].pack('U') if code&.between?(0x20, 0x2FFFF)
        sign.tr("\u00A0", ' ') if sign&.valid_encoding?
      end

      # A link that may leave says where it leads: the buyer has nothing to press.
      def spelled_out(text, rules)
        [LINK, TAG_LINK, AUTOLINK].reduce(text) do |out, link|
          out.gsub(link) { with_address(Regexp.last_match(:label), Regexp.last_match(:target), rules) }
        end
      end

      def with_address(label, target, rules)
        allowed = target.match?(CONTACT_SCHEME) ? rules.contacts : rules.links
        address = target.sub(CONTACT_SCHEME, '')
        return address if label.empty?

        allowed && label.exclude?(address) ? "#{label} (#{address})" : label
      end

      # --- what is not allowed --------------------------------------------

      # Addresses first: a sign in one would hide it. What is taken out can also
      # bring two halves of an address together, so it is looked at again.
      def within(text, rules)
        ROUNDS.times do
          return text unless fragment(text, rules)

          text = without_signs(without_addresses(text, rules), rules)
        end
        text
      end

      def forbidden_address(text, rules)
        return if rules.links && rules.contacts

        from = 0
        while (found = ADDRESS.match(text, from))
          return found unless allowed?(found, rules)

          from = found.end(0)
        end
      end

      def allowed?(found, rules)
        found[:link] ? rules.links : rules.contacts
      end

      def without_addresses(text, rules)
        return text if rules.links && rules.contacts

        text.gsub(ADDRESS) { |written| allowed?(Regexp.last_match, rules) ? written : '' }
      end

      # In the order of the rules, and each sign once: what stands for a sign is
      # not looked through again.
      def without_signs(text, rules)
        rules.forbidden.any? ? text.gsub(signs(rules), rules.replacements) : text
      end

      def signs(rules)
        Regexp.union(rules.forbidden)
      end

      def shortened(written)
        shown = written.grapheme_clusters
        shown.size > FRAGMENT ? "#{shown.first(FRAGMENT).join}…" : written
      end

      # --- length ---------------------------------------------------------

      # Pieces put together into parts within the limit; one that is longer by
      # itself is cut finer by the block. The space at the end of a part does not
      # count: it does not leave.
      def pack(pieces, limit)
        used = 0
        pieces.each_with_object([]) do |piece, parts|
          needed = length(piece.rstrip)
          if parts.any? && used + needed <= limit
            parts.last << piece
            used += length(piece)
          elsif needed <= limit || !block_given?
            parts << +piece
            used = length(piece)
          else
            parts.concat(yield(piece))
            used = length(parts.last)
          end
        end
      end
    end
  end
end
