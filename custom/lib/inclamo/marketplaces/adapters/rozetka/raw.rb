# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # The values of an answer as they may come, whatever its pages promise.
        module Raw
          module_function

          # The number of something, as a text. Zero is none: it stands where
          # there is nothing, and all of that would become one.
          def number(value)
            text = value.to_s
            text if text.valid_encoding? && text.match?(/\A[1-9]\d*\z/)
          end

          # How many there are; nil where that is not said.
          def count(value)
            Integer(value.to_s, 10, exception: false)
          end

          # The objects of a list, or nil where there is no list. PHP writes a
          # list with a gap in it as an object.
          def rows(value)
            value = value.key?('id') ? [value] : value.values if value.is_a?(Hash)
            value.grep(Hash) if value.is_a?(Array)
          end

          # Words the database takes: it knows no NUL and no half of a sign.
          def text(value)
            value = value.to_s if value.is_a?(Numeric)
            value.scrub.delete("\u0000").presence if value.is_a?(String)
          end
        end
      end
    end
  end
end
