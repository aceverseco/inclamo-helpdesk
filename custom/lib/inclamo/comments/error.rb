# frozen_string_literal: true

module Inclamo
  module Comments
    # Everything that can go wrong between us and Meta. `code` and `subcode`
    # are Meta's own numbers when it gave them, `reason` its words for a person
    # (`error_user_msg`, else `message`), `trace_id` its id of the request for
    # Meta's support. No error carries a token, the address of the request or
    # what was sent. `outcome_unknown?` says whether Meta may have acted on the
    # request.
    class Error < StandardError
      attr_reader :code, :subcode, :reason, :http_status, :trace_id

      def initialize(message = nil, code: nil, subcode: nil, reason: nil, http_status: nil, trace_id: nil)
        super(message || self.class.name.demodulize)
        @code = code
        @subcode = subcode
        @reason = reason
        @http_status = http_status
        @trace_id = trace_id
      end

      def outcome_unknown?
        false
      end

      # The code of what a person is told, where the kind of the error does not
      # say it (NotAllowed.of).
      def refusal
        nil
      end

      # The installation has no Meta app, or the Page's inbox and token are gone.
      class NotConfigured < Error; end

      # Meta did not answer within the time limit.
      class Timeout < Error
        def outcome_unknown?
          true
        end
      end

      # The connection failed, or Meta answered with a server error or an error
      # it calls temporary; it may be tried again later.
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

      # The answer could not be read as Meta's JSON.
      class InvalidResponse < Unavailable; end

      # Too many requests now: try again later.
      class Throttled < Error; end

      # The Page's token was refused or has expired: it needs a new sign-in.
      class Unauthorized < Error; end

      # Any other refusal, with Meta's code and words.
      class Refused < Error; end

      # The Page did not grant the permission this call needs.
      class PermissionMissing < Refused; end

      # The comment or the post does not exist any more, or is not the Page's.
      class NotFound < Refused; end

      # Meta blocked the action as spam or against its policy.
      class Blocked < Refused; end
    end
  end
end
