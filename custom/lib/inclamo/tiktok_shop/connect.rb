# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # What the callback does once the state is good (capability
    # tiktok-shop-channel): the seller's authorization code is exchanged once
    # for tokens, the shops the seller authorized are read, and each becomes a
    # connection of the account with an API inbox of its own, named
    # "TikTok Shop · <shop name>".
    #
    # - A shop connected to another account of the installation is refused
    #   and nothing is made for it (the model's validation, and the partial
    #   unique index under concurrency).
    # - A shop this account connected before keeps its row and, while it
    #   still exists, its inbox: the conversations stay where they were.
    # - Each new inbox goes to the account's AI agent the way a new
    #   storefront chat inbox does (Inclamo::Ai::ChangeInboxes), once it is
    #   committed. Without a live AI connection, or when the AI service does
    #   not take it, the team answers there and the settings page says so.
    # - Each connected shop's live products are read at once (CatalogSyncJob).
    class Connect
      INBOX_NAME = 'TikTok Shop · %<shop>s'

      # outcome: connected (at least one shop), connected_elsewhere (every
      # shop is connected to another account), no_shops, not_seller,
      # authorization_failed (TikTok refused the code), tiktok_unavailable,
      # encryption_not_configured. `connected` holds the connections,
      # `elsewhere` the ids of the shops refused.
      Result = Struct.new(:outcome, :connected, :elsewhere, keyword_init: true)

      def self.call(...)
        new(...).call
      end

      def initialize(account:, user:, auth_code:, now: Time.current)
        @account = account
        @user = user
        @auth_code = auth_code
        @now = now
      end

      def call
        return result('encryption_not_configured') unless Chatwoot.encryption_configured?

        grant = Token.exchange(@auth_code)
        return result('not_seller') unless grant.seller?

        shops = authorized_shops(grant)
        return result('no_shops') if shops.empty?

        connect_all(shops, grant)
      rescue Error::Unauthorized, Error::Refused, Error::NotFound => e
        report(e)
        result('authorization_failed')
      rescue Error => e
        report(e)
        result('tiktok_unavailable')
      end

      private

      def connect_all(shops, grant)
        connected = []
        elsewhere = []
        new_inboxes = []
        shops.each do |shop|
          connection, inbox = connect_shop(shop, grant)
          next elsewhere << shop[:id] unless connection

          connected << connection
          new_inboxes << inbox if inbox
        end
        hand_to_agent(new_inboxes)
        read_products(connected)
        Result.new(outcome: connected.any? ? 'connected' : 'connected_elsewhere', connected: connected, elsewhere: elsewhere)
      end

      # Get Authorized Shops: each shop with its id, name, region and the
      # cipher its calls need. An entry without a usable id or cipher is left
      # out rather than guessed.
      def authorized_shops(grant)
        data = Client.new(access_token: grant.access_token).authorized_shops
        Array(data['shops']).filter_map do |shop|
          next unless shop.is_a?(Hash) && Mapping.valid_id?(shop['id']) && shop['cipher'].present?

          { id: shop['id'].to_s, cipher: shop['cipher'].to_s.first(255), name: shop['name'].to_s.strip.first(255).presence,
            region: shop['region'].to_s.first(16).presence }
        end.uniq { |shop| shop[:id] }
      end

      # [connection, the inbox made now or nil], or nil when the shop is
      # connected to another account.
      def connect_shop(shop, grant)
        return if Inclamo::TiktokShopConnection.active.where(shop_id: shop[:id]).where.not(account_id: @account.id).exists?

        record = Inclamo::TiktokShopConnection.find_or_initialize_by(account_id: @account.id, shop_id: shop[:id])
        inbox = nil
        Inclamo::TiktokShopConnection.transaction do
          record.assign_attributes(attributes(shop, grant, connected_at: (record.connected? && record.connected_at) || @now))
          record.save!
          inbox = make_inbox(record) unless record.inbox
        end
        [record, inbox]
      rescue ActiveRecord::RecordInvalid
        raise unless record.errors.of_kind?(:shop_id, :connected_elsewhere)
      rescue ActiveRecord::RecordNotUnique
        # Another account connected the shop at the same instant.
        nil
      end

      # A shop connected already keeps the time it was first connected; its
      # authorization is only renewed.
      def attributes(shop, grant, connected_at:)
        { shop_cipher: shop[:cipher], shop_name: shop[:name], shop_region: shop[:region],
          access_token: grant.access_token, access_token_expires_at: grant.access_token_expires_at,
          refresh_token: grant.refresh_token, refresh_token_expires_at: grant.refresh_token_expires_at,
          seller_base_region: grant.seller_base_region.presence, granted_scopes: grant.granted_scopes,
          status: Inclamo::TiktokShopConnection::ACTIVE_STATUS, last_error: nil, connected_at: connected_at, disconnected_at: nil }
      end

      def make_inbox(record)
        inbox = Mapping.create_inbox!(record, name: format(INBOX_NAME, shop: record.shop_name.presence || record.shop_id))
        # People conversations can be assigned to; whom else to add is the team's choice.
        inbox.add_members(@account.administrators.pluck(:id))
        record.update!(inbox: inbox)
        inbox
      end

      # Never raises: the shops are connected either way, and the settings
      # page shows who answers each one.
      def hand_to_agent(inboxes)
        return if inboxes.empty? || !Inclamo::AiConnection.active_for(@account.id)

        Inclamo::Ai::ChangeInboxes.call(account: @account, user: @user, inbox_ids: ->(current) { current + inboxes.map(&:id) })
      rescue StandardError => e
        Rails.logger.warn("[inclamo] the AI agent of account #{@account.id} was not given the TikTok Shop inboxes #{inboxes.map(&:id)}: #{e.class}")
        nil
      end

      # The team's product picker and the AI agent find the shop's products
      # from the start, not only after the nightly sync.
      def read_products(connections)
        connections.each { |connection| Inclamo::TiktokShop::CatalogSyncJob.perform_later(connection.id) }
      end

      def report(error)
        Rails.logger.warn("[inclamo] a TikTok Shop authorization for account #{@account.id} failed: #{error.class} " \
                          "code=#{error.code.inspect} request_id=#{error.request_id.inspect}")
      end

      def result(outcome)
        Result.new(outcome: outcome, connected: [], elsewhere: [])
      end
    end
  end
end
