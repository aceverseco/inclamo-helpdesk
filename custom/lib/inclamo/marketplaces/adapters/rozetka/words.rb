# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # Texts of Rozetka as people read them: they come with the signs of a page
        # written out ("&quot;"), and some with its tags.
        module Words
          MAX_LINE = 255
          BREAK = %r{<(?:br|/p)\s*/?>}i
          TAG = %r{</?[a-z][^<>]*>}i

          private

          def words(value, html: nil)
            text = Raw.text(value) || return
            text = text.gsub(BREAK, "\n").gsub(TAG, '') if Raw.count(html) == 1
            CGI.unescapeHTML(text).strip.presence
          end

          def line(value)
            words(value)&.squish&.first(MAX_LINE).presence
          end

          def address(value)
            Raw.text(value)&.then { |url| url if url.match?(%r{\Ahttps?://\S+\z}i) }
          end
        end
      end
    end
  end
end
