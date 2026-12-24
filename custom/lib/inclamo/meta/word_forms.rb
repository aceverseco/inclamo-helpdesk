# frozen_string_literal: true

module Inclamo
  module Meta
    # A name or another word as a sentence may bend it. Ukrainian and Russian
    # change its end: Олена is called "Олено", and of "коричневий" the boots are
    # "коричневі". A few names change inside as well ("Ользі"), and those are
    # not found.
    module WordForms
      BENT = /\A[\p{Cyrillic}'’ʼ-]{3,}\z/
      ENDING = /[аеєиіїйоуьюяыэё]{1,2}\z/i

      module_function

      # The source of a Regexp for it, without the boundaries of a word.
      def of(words)
        words.split.map { |word| of_one(word) }.join('\s+')
      end

      def of_one(word)
        stem = word.sub(ENDING, '')
        return Regexp.escape(word) unless word.match?(BENT) && stem.length > 1

        "#{Regexp.escape(stem)}\\p{Cyrillic}{0,#{stem.length > 2 ? 4 : 2}}"
      end
      private_class_method :of_one
    end
  end
end
