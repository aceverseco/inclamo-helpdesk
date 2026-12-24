# frozen_string_literal: true

module Inclamo
  module Meta
    # Why Meta gave no page of a listing, as the status the team sees at the
    # source. Carries Meta's code and never its words, a token or an address.
    class Error < StandardError
      # Sign in to Facebook again: the token expired or was withdrawn.
      RECONNECT = 'reconnect'
      # The connection lacks a permission, or Meta does not show it the source.
      PERMISSION = 'permission'
      RATE_LIMITED = 'rate_limited'
      UNAVAILABLE = 'unavailable'

      RECONNECT_CODES = [102, 190].freeze
      PERMISSION_CODES = [3, 10, *200..299].freeze
      RATE_LIMIT_CODES = [4, 17, 32, 341, 613, 80_001, 80_002, 80_006].freeze
      INVALID_PARAMETER = 100
      # The object does not exist or the token may not read it, and Meta does
      # not say which: this subcode, or, for a Page whose connection lacks
      # pages_read_engagement, no subcode and only these words.
      UNREADABLE_SUBCODE = 33
      UNREADABLE_WORDS = /missing permission/i

      attr_reader :status, :code, :subcode

      def initialize(status, code: nil, subcode: nil)
        super(["Meta: #{status}", code, subcode].compact.join(' '))
        @status = status
        @code = code
        @subcode = subcode
      end

      # The error of an answer: `details` is its `error` object, if it had one.
      def self.of(http_status, details)
        details = {} unless details.is_a?(Hash)
        code = details['code'].to_i
        subcode = details['error_subcode'].to_i
        status = if RECONNECT_CODES.include?(code) then RECONNECT
                 elsif PERMISSION_CODES.include?(code) || unreadable?(code, subcode, details['message']) then PERMISSION
                 elsif RATE_LIMIT_CODES.include?(code) || http_status == 429 then RATE_LIMITED
                 else UNAVAILABLE
                 end
        new(status, code: code.nonzero? || http_status, subcode: subcode.nonzero?)
      end

      def self.unreadable?(code, subcode, words)
        code == INVALID_PARAMETER && (subcode == UNREADABLE_SUBCODE || words.to_s.match?(UNREADABLE_WORDS))
      end
      private_class_method :unreadable?

      # Whether the same request may succeed later without anyone acting. An
      # invalid parameter stays one: Meta says so of the cursor of a page too
      # deep in the list, and of one that is no longer valid.
      def transient?
        code != INVALID_PARAMETER && [RATE_LIMITED, UNAVAILABLE].include?(status)
      end

      # Whether the comment or publication that was asked for is not there, for
      # a token that reads the rest of the source: deleted, in other words.
      def gone?
        code == INVALID_PARAMETER && subcode == UNREADABLE_SUBCODE
      end

      # Whether Meta said nothing of what it was asked: no answer, too many
      # calls, or a failure of its own (codes 1 and 2, -1 of Instagram, or no
      # code at all). A refusal with a code that is not known here is an answer.
      def silent?
        status == RATE_LIMITED || (status == UNAVAILABLE && (code.nil? || [-1, 1, 2, *500..599].include?(code)))
      end

      # Whether there was no answer within the time the call had.
      def timed_out?
        cause.is_a?(Timeout::Error)
      end
    end
  end
end
