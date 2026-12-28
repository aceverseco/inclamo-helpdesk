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
        # Operators, then regions.
        CODE = '(?:39|50|6[3678]|7[357]|89|9[1-9]|3[1-8]|4[13-8]|5[1-7]|6[1259])'
        REST = "(?>\\d{3}#{GAP}\\d{2}#{GAP}\\d{2}|\\d{2}#{GAP}\\d{2}#{GAP}\\d{3}|\\d{2}#{GAP}\\d{3}#{GAP}\\d{2})".freeze
        COUNTRY = "(?:(?:\\+|00)#{GAP})?38".freeze
        # 0671234567, (067) 123-45-67, 8 067 123 45 67, 380 (67) 123-45-67.
        USUAL = "(?:#{COUNTRY}#{GAP}0#{GAP}|(?:8#{GAP})?\\(?0)#{CODE}#{GAP}#{REST}".freeze
        # A longer code of a region: (0312) 61-23-45, 0312 61-23-45, (03122) 2-34-56.
        REGIONAL = "\\(0[3-6]\\d{2}\\)#{GAP}(?:\\d{2}#{GAP}\\d{2}#{GAP}\\d{2}|\\d{3}#{GAP}\\d{3})" \
                   "|0[3-6]\\d{2}[ ]\\d{2}-\\d{2}-\\d{2}|\\(0[3-6]\\d{3}\\)#{GAP}\\d#{GAP}\\d{2}#{GAP}\\d{2}".freeze
        # 0 800 123 456, 0 800 30 20 10.
        FREE = "(?:#{COUNTRY}#{GAP})?0#{GAP}[89]00#{GAP}(?:\\d{3}#{GAP}\\d{3}|\\d{2}#{GAP}\\d{2}#{GAP}\\d{2})".freeze
        # "Viber0671234567"; after any other Latin letter it is an article.
        BEFORE = '(?:(?<![\w+])|(?<=viber|telegram|whatsapp|signal|phone|tel|mob))'
        UKRAINIAN = /#{BEFORE}(?:#{USUAL}|#{REGIONAL}|#{FREE})(?!\w)/i

        # TikTok Shop's two others: with a plus, and North American.
        INTERNATIONAL = /(?<![\w+])\+\s?\d(?:[\s().-]{0,2}\d){6,14}(?!\w)/
        AMERICAN = /(?<![\w.+-])(?:\(\d{3}\)\s?|\d{3}[.-])\d{3}[.-]\d{4}(?!\w)/

        PHONE = Regexp.union(UKRAINIAN, INTERNATIONAL, AMERICAN)
      end
    end
  end
end
