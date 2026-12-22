# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # A product or order card for a TikTok Shop conversation (capability
    # tiktok-shop-channel, docs/ai-connector.md §5.5): checked against TikTok
    # before anything is posted, then posted as an outgoing message whose
    # content_attributes name the card (Mapping.card_attributes). The send
    # job leaves it to the buyer as TikTok's PRODUCT_CARD or ORDER_CARD; the
    # message's text only tells the team which card was sent.
    #
    # - A product card names a product live in the shop's TikTok listing,
    #   read from TikTok now (Products#live_product).
    # - An order card names one of the conversation buyer's orders (Orders#owned).
    class Cards
      # The card cannot be sent; `code` is the answer's error, `http_status` its status.
      class Refused < StandardError
        attr_reader :code, :http_status

        def initialize(code, http_status)
          super(code.to_s)
          @code = code
          @http_status = http_status
        end
      end

      def initialize(connection:, conversation:, client: nil)
        @connection = connection
        @conversation = conversation
        @client = client
      end

      # { content:, content_attributes: } of the card `params` names
      # ({"type" => "product", "product_id" => ...} or {"type" => "order",
      # "order_id" => ...}), or Refused. TikTok's own failures are raised.
      def prepare(params)
        params = params.to_h.stringify_keys
        case params['type']
        when 'product' then product_card(params['product_id'])
        when 'order' then order_card(params['order_id'])
        else raise Refused.new(:invalid_request, :unprocessable_entity)
        end
      end

      private

      def product_card(product_id)
        raise Refused.new(:invalid_request, :unprocessable_entity) unless product_id.is_a?(String) && Mapping.valid_id?(product_id)

        row = Products.new(@connection, client: client).live_product(product_id)
        raise Refused.new(:product_not_live, :unprocessable_entity) unless row

        card('product', product_id, title: plain(row.title))
      end

      def order_card(order_id)
        raise Refused.new(:invalid_request, :unprocessable_entity) unless order_id.is_a?(String) && Mapping.valid_id?(order_id)
        raise Refused.new(:order_not_found, :not_found) unless Orders.new(connection: @connection, conversation: @conversation, client: client).owned(order_id)

        card('order', order_id, id: order_id)
      end

      def card(type, id, **words)
        { content: I18n.t("inclamo.tiktok_shop.cards.#{type}", locale: Mapping.locale(@conversation.account), **words),
          content_attributes: Mapping.checked_card_attributes(type, id, @conversation) }
      end

      # A title as plain words: no Liquid, which an outgoing message would render.
      def plain(title)
        title.to_s.gsub(/\{[{%]|[%}]\}/, '').strip
      end

      def client
        @client ||= Client.for_connection(@connection)
      end
    end
  end
end
