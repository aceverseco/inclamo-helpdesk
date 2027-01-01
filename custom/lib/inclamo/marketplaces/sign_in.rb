# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Connects an account of a platform with a sign-in (capability
    # olx-connection), in two steps with the platform's own page between them:
    # `start` gives the address of that page, `finish` takes the code the seller
    # comes back with.
    #
    # The account's number at the platform tells which connection it is. An
    # account that was connected here before comes back to its row and its inbox,
    # whether an administrator pressed "Sign in again" or connected it anew; only
    # "Sign in again" insists on the account it was pressed for.
    module SignIn
      # The platform's page, and what this browser has to bring back.
      Started = Data.define(:authorize_url, :browser_token) do
        # Never prints the state, which is in the address.
        def inspect
          "#<#{self.class.name}>"
        end
        alias_method :to_s, :inspect
      end

      module_function

      # Raises Refusal: :platform_not_offered, :country_not_offered or
      # :encryption_missing. With a `connection` its own country counts, and a
      # platform that is no longer offered is no obstacle, as for a key.
      def start(account:, user:, platform:, country: nil, connection: nil)
        country = connection ? connection.country : chosen(platform, country)
        look_at_terms!(platform, country, connection)
        issued = AuthorizationState.issue(account: account, user: user, platform: platform, country: country, connection: connection)
        candidate = Inclamo::MarketplaceConnection.new(platform: platform, options: { 'country' => country })
        Started.new(authorize_url: Marketplaces.adapter(candidate, purpose: :check).authorize_url(issued.state), browser_token: issued.browser_token)
      end

      # What came of it: :connected, :reconnected, :state_invalid (what it was
      # started for is not there any more), :code_refused, :application_refused,
      # :no_answer, :connected_elsewhere or :another_account.
      def finish(account:, platform:, country:, code:, connection_id: nil)
        connection = connection_id && Inclamo::MarketplaceConnection.find_by!(id: connection_id, account_id: account.id, platform: platform)
        look_at_terms!(platform, country, connection)
        access = GrantedAccess.new(platform: platform, country: country)
        identity = access.check!(code)
        connection ? bring_back(connection, access, identity) : connect(account, platform, country, access, identity)
      rescue ActiveRecord::RecordNotFound
        :state_invalid
      rescue Refusal => e
        result(e)
      end

      # The country asked for, or the only one there is.
      def chosen(platform, country)
        return country.to_s.strip.downcase if country.present?

        offered = Marketplaces.adapter_class(platform)&.countries.to_a
        offered.first.code if offered.one?
      end

      def look_at_terms!(platform, country, connection)
        adapter = Marketplaces.adapter_class(platform)
        raise Refusal, :platform_not_offered unless adapter&.oauth?
        raise Refusal, :platform_not_offered unless connection || Marketplaces.offered?(platform)
        raise Refusal, :country_not_offered unless adapter.countries.map(&:code).include?(country)
        raise Refusal, :encryption_missing unless Chatwoot.encryption_configured?
      end

      def connect(account, platform, country, access, identity)
        found = earlier(account, platform, identity)
        return bring_back(found, access, identity) if found

        name = identity.name.presence || identity.external_account_id
        Connect.new(account: account, platform: platform, name: name, credentials: nil).save(access, identity, options: { 'country' => country })
        :connected
      rescue Refusal => e
        # Another return may have connected it to this account at the same moment.
        found = earlier(account, platform, identity) if e.code == :connected_elsewhere
        found ? bring_back(found, access, identity) : raise
      end

      # One that still holds the account goes before those that were disconnected.
      def earlier(account, platform, identity)
        rows = Inclamo::MarketplaceConnection.where(account_id: account.id, platform: platform, external_account_id: identity.external_account_id)
                                             .where.not(inbox_id: nil)
        rows.live.first || rows.order(:id).last
      end

      # `connection` as it was found, before the platform was asked where that is
      # known: somebody may have disconnected the shop since. That is the later
      # word, and the sign-in has to be started again.
      def bring_back(connection, access, identity)
        saved = ReplaceCredentials.new(connection: connection, credentials: nil).save(access, identity)
        saved.connected? ? :reconnected : :state_invalid
      end

      # Starting again meets the terms that are missing now, and says which.
      def result(refusal)
        case refusal.code
        when :another_shop then :another_account
        when :platform_not_offered, :country_not_offered, :encryption_missing then :state_invalid
        else refusal.code
        end
      end
      private_class_method :chosen, :look_at_terms!, :connect, :earlier, :bring_back, :result
    end
  end
end
