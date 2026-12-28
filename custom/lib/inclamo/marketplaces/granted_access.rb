# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The access a seller gave by signing in at the platform (capability
    # olx-connection), in the place EnteredKey has for a key. `check!` exchanges
    # the code the seller came back with and then reads the account with what it
    # brought, before anything is saved.
    class GrantedAccess
      # For all the calls together: the seller waits for the page, and the web
      # server gives a request up after 15 seconds.
      TIME_LIMIT = 12 # seconds

      def initialize(platform:, country:)
        @platform = platform
        @country = country
      end

      # Whose account it is: an Identity with the number. Raises Refusal.
      def check!(code)
        ::Timeout.timeout(TIME_LIMIT) { identity(code) }
      rescue ::Timeout::Error
        refuse(:no_answer, Error::Timeout.new('the platform did not answer within the time limit'))
      end

      # What a connection keeps of the access. Tokens change, so the account is
      # known by its number.
      def attributes(identity)
        { credentials: @tokens.credentials, credential_expires_at: @tokens.expires_at, renewal_expires_at: @tokens.renewal_expires_at,
          credential_digest: Marketplaces.account_digest(@platform, identity.external_account_id) }
      end

      # Never prints a token.
      def inspect
        "#<#{self.class.name} platform=#{@platform.inspect} country=#{@country.inspect}>"
      end

      private

      def identity(code)
        candidate = Inclamo::MarketplaceConnection.new(platform: @platform, options: { 'country' => @country })
        @tokens = ask(:code_refused) { Marketplaces.adapter(candidate, purpose: :check).exchange(code) }
        candidate.credentials = @tokens.credentials
        ask(:no_answer) do
          Marketplaces.adapter(candidate, purpose: :check).check.tap do |found|
            raise Error::InvalidResponse, 'the platform did not say whose account it is' if found.external_account_id.blank?
          end
        end
      end

      # `refused` is what another refusal of the call means: of the code, or of
      # a question that says nothing about the seller.
      def ask(refused)
        yield
      rescue Error::Forbidden => e
        refuse(:application_refused, e)
      rescue Error::Unauthorized => e
        refuse(:code_refused, e)
      rescue Error::Refused, Error::NotFound => e
        refuse(refused, e)
      rescue Error => e
        refuse(:no_answer, e)
      end

      # The message of an Error names neither the code nor a token.
      def refuse(code, error)
        Rails.logger.warn("[inclamo] a sign-in at #{@platform} was not taken: #{error.class}: #{error.message}")
        raise Refusal, code, cause: nil
      end
    end
  end
end
