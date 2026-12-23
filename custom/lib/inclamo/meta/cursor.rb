# frozen_string_literal: true

module Inclamo
  module Meta
    # Where an answer of the gallery stopped in each listing, as the text the
    # browser sends back for more. It names listings and Meta's page cursors,
    # never a token, and opens nothing: the caller looks the listings up among
    # the sources the member may see now.
    module Cursor
      class Invalid < StandardError; end

      MAX_AFTER = 2000
      # The cursor travels in the address of a request, which has to stay short.
      MAX_PASSED = 200

      # `positions`: { listing key => [after, last] }, `last` being the place
      # of the last publication taken, [seconds, id], or nil. `passed`: the
      # ids of the bindings whose publications were seen so far
      # (PublicationFilter#passed), at most MAX_PASSED.
      def self.dump(positions, passed = [])
        entries = positions.map { |key, (after, last)| [key, after, *last] }
        Base64.urlsafe_encode64([entries, passed].to_json, padding: false)
      end

      # { positions:, passed: }, as they were given to dump.
      def self.load(text)
        json = Base64.urlsafe_decode64(text.to_s).force_encoding(Encoding::UTF_8)
        raise Invalid unless json.valid_encoding?

        parts = JSON.parse(json)
        raise Invalid unless parts.is_a?(Array) && parts.size == 2 && entries?(parts.first) && passed?(parts.last)

        { positions: parts.first.to_h { |key, after, *last| [key, [after, last.presence]] }, passed: parts.last }
      rescue ArgumentError, JSON::ParserError
        raise Invalid
      end

      def self.entries?(entries)
        entries.is_a?(Array) && entries.any? && entries.all? { |entry| entry?(entry) }
      end

      def self.entry?(entry)
        return false unless entry.is_a?(Array)

        key, after, seconds, id = entry
        key.is_a?(String) && (after.nil? || (after.is_a?(String) && after.length.between?(1, MAX_AFTER))) &&
          (entry.size == 2 || (entry.size == 4 && seconds.is_a?(Integer) && id.is_a?(String)))
      end

      def self.passed?(ids)
        ids.is_a?(Array) && ids.size <= MAX_PASSED && ids.all?(Integer)
      end
      private_class_method :entries?, :entry?, :passed?
    end
  end
end
