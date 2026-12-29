# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Everything that can go wrong between us and a marketplace; an adapter
    # raises nothing else. No error's message carries a key, a body or a
    # buyer's words. `outcome_unknown?` says whether the platform may have
    # acted on the request.
    class Error < StandardError
      attr_reader :http_status

      def initialize(message = nil, http_status: nil)
        super(message)
        @http_status = http_status
      end

      def outcome_unknown?
        false
      end

      # The platform does not take the key: it is wrong, ended or was deleted.
      class Unauthorized < Error; end

      # The key is good, and a right is missing. `right` names it where the
      # adapter knows which one: a symbol, worded in the locale files. `problem`
      # is what the connection keeps of it: :right_missing, or
      # :application_refused where the platform does not take the installation's
      # application; that is its operator's to repair, and no shop is to blame.
      class Forbidden < Error
        attr_reader :right, :problem

        def initialize(message = nil, right: nil, problem: :right_missing, **)
          super(message, **)
          @right = right
          @problem = problem
        end
      end

      # Too many requests now. `retry_after`: the seconds the platform named, or nil.
      class Throttled < Error
        attr_reader :retry_after

        def initialize(message = nil, retry_after: nil, **)
          super(message, **)
          @retry_after = retry_after
        end
      end

      # The platform shut our address out, whatever the key.
      class EgressBlocked < Throttled; end

      # We held the call back ourselves (Budget): the platform was not asked and
      # has nothing against it. `retry_after` is the rest of the minute.
      class OverBudget < Throttled; end

      # The same for one method of the platform (MethodBudget). `retry_after` is
      # when the first of its calls is a minute old: no minute of the clock, and
      # another time for each shop.
      class MethodOverBudget < OverBudget; end

      # The platform did not answer within the time limit.
      class Timeout < Error
        def outcome_unknown?
          true
        end
      end

      # The connection broke off, or the platform answered with a server error;
      # it may be tried again later.
      class Unavailable < Error
        def outcome_unknown?
          true
        end
      end

      # No connection could be opened: the request was never sent.
      class Unreachable < Unavailable
        def outcome_unknown?
          false
        end
      end

      # The answer is not what the platform's documentation describes.
      class InvalidResponse < Unavailable; end

      class NotFound < Error; end

      # The dialog takes no more messages.
      class ThreadClosed < Error; end

      # Any other refusal. `reason` as a string is the platform's own words, as
      # a symbol a text of ours, when the platform was not asked.
      class Refused < Error
        attr_reader :reason

        def initialize(message = nil, reason: nil, **)
          super(message, **)
          @reason = reason
        end
      end
    end
  end
end
