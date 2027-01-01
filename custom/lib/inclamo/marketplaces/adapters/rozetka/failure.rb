# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # Which of our errors an answer stands for that is no success. Every
        # failure Rozetka documents comes under the status 200, as
        # { success: false, errors: { message, code, description, details } }, so
        # its code decides, and the status only where there is no code we know.
        # Rozetka's words are in `reason` alone: a message of an error is logged.
        class Failure
          # Two of them are of the token itself, two of its session; the pages
          # show now one, now another for a key that is no good.
          KEY_REFUSED = [1018, 1020, 5401, 6001].freeze
          ACCESS_DENIED = 1010
          NOT_FOUND = [1019, 1021, 1404, 5404].freeze
          # Unforeseen errors, a broken queue, maintenance, and an e-mail that did
          # not leave: a message sent with the call may be there all the same.
          UNAVAILABLE = [0, 1003, 1015, 1016, 5503].freeze
          MAX_WORDS = 200

          # `answer` is an Http::Answer, `right` what the key needed for the call.
          def self.of(answer, right = nil)
            new(answer, right).error
          end

          def initialize(answer, right)
            @answer = answer
            @right = right
            said = answer.json
            @refused = said.is_a?(Hash) && said['success'] == false
            @errors = @refused && said['errors'].is_a?(Hash) ? said['errors'] : {}
          rescue Error::InvalidResponse
            @refused = false
            @errors = {}
          end

          # Whether Rozetka itself says no.
          def refused?
            @refused
          end

          def error
            return Error::Throttled.new(message, retry_after: @answer.retry_after, **details) if status == 429

            by_code || by_status
          end

          private

          def by_code
            case code
            when *KEY_REFUSED then Error::Unauthorized.new(message, **details)
            when ACCESS_DENIED then Error::Forbidden.new(message, right: @right, **details)
            when *NOT_FOUND then Error::NotFound.new(message, **details)
            when *UNAVAILABLE then Error::Unavailable.new(message, **details)
            end
          end

          def by_status
            return Error::Unavailable.new(message, **details) if status >= 500
            return Error::Unauthorized.new(message, **details) if status == 401
            return Error::Refused.new(message, reason: words, **details) if refused?

            Error::InvalidResponse.new(message, **details)
          end

          def status
            @answer.status
          end

          def code
            Integer(@errors['code'].to_s, 10, exception: false)
          end

          def message
            "rozetka answered #{status}#{" with the code #{code}" if code}"
          end

          def details
            { http_status: status }
          end

          def words
            Raw.text(@errors['description'])&.squish&.first(MAX_WORDS).presence
          end
        end
      end
    end
  end
end
