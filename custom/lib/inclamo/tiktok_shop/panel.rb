# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # The TikTok Shop section of a conversation (capability
    # tiktok-shop-channel): the buyer's orders of this shop from TikTok Shop,
    # read only, and the order of the newest order card in the conversation
    # with its tracking. Nothing of Shopify is read here, and the section
    # offers no order action: orders are handled in TikTok Shop.
    #
    # `state` says what the section is:
    # - ready: the orders were read (possibly none);
    # - not_connected: the shop is not connected any more (`connection.status`);
    # - no_buyer: TikTok named no buyer for the conversation;
    # - unavailable: TikTok did not answer, or refused to (`reason`).
    class Panel
      CARD_LOOKBACK = 20

      def initialize(connection:, conversation:, client: nil)
        @connection = connection
        @conversation = conversation
        @client = client
      end

      def as_json(*)
        base = { connection: { status: @connection.status, shop_name: @connection.shop_name, shop_region: @connection.shop_region },
                 orders: [], card_order: nil }
        return base.merge(state: 'not_connected') unless @connection.connected? && TiktokShop.configured?

        orders = Orders.new(connection: @connection, conversation: @conversation, client: @client)
        return base.merge(state: 'no_buyer') unless orders.buyer_user_id

        base.merge(state: 'ready', orders: orders.list, card_order: card_order(orders))
      rescue Error => e
        base.merge(state: 'unavailable', reason: e.class.name.demodulize.underscore)
      end

      private

      # The order of the newest order card of the conversation, the buyer's
      # or one sent to them, when it is one of the buyer's orders. TikTok
      # answered for the buyer's orders by now, so its refusal of this one
      # leaves them shown.
      def card_order(orders)
        id = newest_order_card_id
        id && orders.find(id)
      rescue Error::Refused => e
        Rails.logger.warn("[inclamo] TikTok Shop card order not read for conversation #{@conversation.id}: #{e.class.name} #{e.code}")
        nil
      end

      # Chatwoot keeps a message's content_attributes as a JSON string inside
      # its json column (Message's store with a JSON coder), so the value is
      # unwrapped first, as Chatwoot's own Message.not_forwarded does.
      def newest_order_card_id
        @conversation.messages.where(message_type: %i[incoming outgoing], private: false)
                     .where("(messages.content_attributes #>> '{}')::jsonb -> ? ->> 'type' = 'order'", Mapping::CARD_ATTRIBUTE)
                     .reorder(created_at: :desc, id: :desc).limit(CARD_LOOKBACK)
                     .lazy.filter_map { |message| Mapping.card(message)&.fetch('id') }.first
      end
    end
  end
end
