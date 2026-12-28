# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # One call to the platform of a saved connection, with an access that is
    # good (Marketplaces.with_fresh_token). For a platform with a key it only
    # makes the call. A platform with a sign-in gives an access that ends within
    # minutes and the right to renew it:
    #
    # - An access that has ended, or ends within the adapter's `renew_ahead`, is
    #   renewed before the call. One the platform refuses all the same is renewed
    #   too, and the call is made once more: a refused call did nothing there, so
    #   that holds for a reply as well.
    # - Of several callers one renews. The connection's row is locked for that
    #   one request; the others wait for it and take the access it brought.
    # - What a renewal brings is kept at once, whatever becomes of the call: the
    #   renewal token before it may be good no more. So nothing here may run
    #   inside a transaction, which could take it back.
    # - The platform does not renew the access, or refuses the new one too: the
    #   connection is `refused` (MarketplaceConnection#refuse!) and Unauthorized
    #   is raised. Any other failure of a renewal says nothing against the
    #   seller and leaves the connection as it is.
    class FreshToken
      NO_ACCESS = 'the connection has no access any more'

      def initialize(connection, purpose:)
        @connection = connection
        @purpose = purpose
        @platform = Marketplaces.adapter_class(connection.platform)
      end

      def call
        return yield(adapter) unless @platform.oauth?
        raise 'an access must not be renewed inside a transaction' if in_transaction?
        raise Error::Unauthorized, NO_ACCESS unless connection.connected?

        renew(access) if ended?
        begin
          tried = access
          return yield(adapter)
        rescue Error::Unauthorized
          renew(tried)
        end
        last_try { yield(adapter) }
      end

      private

      attr_reader :connection

      def adapter
        Marketplaces.adapter(connection, purpose: @purpose)
      end

      # What tells one access from another. A platform may answer a renewal with
      # the same token and another end.
      def access
        [connection.credentials, connection.credential_expires_at]
      end

      # An end the platform did not tell is known only by its refusal.
      def ended?
        ends = connection.credential_expires_at
        ends.present? && ends <= @platform.renew_ahead.seconds.from_now
      end

      # Another caller may have brought a new access since: then this refusal
      # says nothing about the seller.
      def last_try
        tried = access
        yield
      rescue Error::Unauthorized => e
        locked { connection.refuse! if access == tried }
        raise e unless connection.connected?

        raise Error::Unreachable, 'the access was renewed by another call meanwhile', cause: nil
      end

      # Brings another access than `old`, which is of no use any more. The error
      # leaves only after the row is let go, or a refusal could not be kept.
      def renew(old)
        failure = locked { renewal(old) }
        raise failure if failure
      end

      def locked(&)
        connection.with_lock(&)
      rescue ActiveRecord::RecordNotFound
        raise Error::Unauthorized, NO_ACCESS, cause: nil
      rescue ActiveRecord::QueryCanceled, ActiveRecord::LockWaitTimeout
        raise Error::Unreachable, 'another renewal of the access took too long', cause: nil
      end

      # Under the lock. Nil, or what is to be raised.
      def renewal(old)
        return Error::Unauthorized.new(NO_ACCESS) unless connection.connected?
        return unless access == old

        keep(adapter.renew)
        nil
      rescue Error::Unauthorized => e
        connection.refuse!
        e
      rescue Error => e
        not_called(e)
      end

      def keep(tokens)
        connection.update!(credentials: tokens.credentials, credential_expires_at: tokens.expires_at,
                           renewal_expires_at: tokens.renewal_expires_at)
      end

      # A renewal without an answer leaves open what became of the renewal, not
      # of the call: that one was never made, or was refused.
      def not_called(error)
        return error unless error.outcome_unknown?

        Error::Unreachable.new("the access was not renewed: #{error.message}", http_status: error.http_status)
      end

      def in_transaction?
        Inclamo::MarketplaceConnection.connection.current_transaction.joinable?
      end
    end
  end
end
