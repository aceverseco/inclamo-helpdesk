# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Text
      # Phone numbers as people in Ukraine write them, told from the other
      # numbers a shop writes: a parcel, an account, an article, sizes, a price.
      #
      # A Ukrainian number is known by the code of an operator or a region and by
      # its groups, 3-2-2 in any order: nobody writes a parcel or an account so.
      # TikTok Shop's pattern for a number with a zero in front looks at neither
      # and would take an article for a phone.
      module Numbers
        # What stands between two groups: "067 - 123", "(067) 123", "067/123".
        GAP = '[ \t\u00A0\u202F\u2009.()/_\u2010-\u2015\u2212-]{0,3}'
        # The same without what may stand in a sum: "0-67", "0 (67)", not "0,67".
        SPLIT = '[ \t\u00A0\u202F\u2009(\u2010-\u2015\u2212-]{0,3}'
        OPERATOR = '(?:39|50|6[3678]|7[357]|89|9[1-9])'
        # Operators, then regions.
        CODE = "(?:#{OPERATOR}|3[1-8]|4[13-8]|5[1-7]|6[1259])".freeze
        THREE_FIRST = "\\d{3}#{GAP}\\d{2}#{GAP}\\d{2}".freeze
        REST = "(?>#{THREE_FIRST}|\\d{2}#{GAP}\\d{2}#{GAP}\\d{3}|\\d{2}#{GAP}\\d{3}#{GAP}\\d{2})".freeze
        COUNTRY = "(?:(?:\\+|00)#{GAP})?38".freeze
        FIRST = "(?:#{COUNTRY}#{GAP}0#{GAP}|(?:8#{GAP})?\\(?0)".freeze
        # 0671234567, (067) 123-45-67, 8 067 123 45 67, 380 (67) 123-45-67. With
        # the zero apart in the usual groups only, and not in a row of numbers that
        # goes on: 0 67 123 45 67, 0(67)1234567.
        USUAL = "#{FIRST}#{CODE}#{GAP}#{REST}|(?:8#{GAP})?0#{SPLIT}#{CODE}#{GAP}#{THREE_FIRST}(?! \\d\\d(?!\\d))".freeze
        # 067 1 234 567, 0671 234 567.
        BY_THREES = "#{FIRST}#{OPERATOR}#{GAP}\\d[ \u00A0-]\\d{3}[ \u00A0-]\\d{3}".freeze
        # A longer code of a region: (0312) 61-23-45, 0312 61-23-45, 0312-61-23-45,
        # 0312 612345, (03122) 2-34-56.
        REGIONAL = "\\(0[3-6]\\d{2}\\)#{GAP}(?:\\d{2}#{GAP}\\d{2}#{GAP}\\d{2}|\\d{3}#{GAP}\\d{3})" \
                   "|0[3-6]\\d{2}[ -](?:\\d{2}-\\d{2}-\\d{2}|\\d{6})|\\(0[3-6]\\d{3}\\)#{GAP}\\d#{GAP}\\d{2}#{GAP}\\d{2}".freeze
        # 0 800 123 456, 0800 30 20 10.
        FREE = "(?:#{COUNTRY}#{GAP})?0#{GAP}[89]00#{GAP}(?:\\d{3}#{GAP}\\d{3}|\\d{2}#{GAP}\\d{2}#{GAP}\\d{2})".freeze
        # "Viber0671234567"; after any other Latin letter it is an article.
        BEFORE = '(?:(?<![\w+])|(?<=viber|telegram|whatsapp|signal|phone|tel|mob))'
        UKRAINIAN = /#{BEFORE}(?:#{USUAL}|#{BY_THREES}|#{REGIONAL}|#{FREE})(?!\w)/i

        # What a plus stands before that is no phone: sizes ("+39 40 41"), and a sum
        # or two ("+1 000 000", "+10 000-15 000 грн").
        SIZES = '\d{2}(?:[ \u00A0-]\d{2})+(?![ \u00A0().-]{0,2}\d)'
        THOUSANDS = '\d{1,3}(?:[ \u00A0]\d{3})+'
        COUNTED = '[ \u00A0]?(?:[₴$€]|(?:грн|гривень|гривні|uah|usd|eur|дол|доларів|євро|шт|од)(?![[:alpha:]]))'
        SUMS = "#{THOUSANDS}(?:(?<=000)(?!\\d)|(?:[,.]\\d{1,2})?#{COUNTED}|[ \u00A0]?[\u2010-\u2015\u2212-][ \u00A0]?#{THOUSANDS}(?!\\d))".freeze
        # Of another country, with a plus; Polish, German and the like also with two
        # zeros and in groups (0048 501 234 567); North American.
        INTERNATIONAL = /(?<![\w+])\+(?!#{SIZES}|#{SUMS})\d(?:[\s().-]{0,2}\d){6,14}(?!\w)/i
        WITH_ZEROS = /(?<![\w+.,-])00[34]\d{1,2}(?:[ \u00A0-]\d{2,3}){3,4}(?![ \u00A0-]?\d|\w)/
        AMERICAN = /(?<![\w.+-])(?:\(\d{3}\)\s?|\d{3}[.-])\d{3}[.-]\d{4}(?!\w)/

        PHONE = Regexp.union(UKRAINIAN, INTERNATIONAL, WITH_ZEROS, AMERICAN)
      end
    end
  end
end
