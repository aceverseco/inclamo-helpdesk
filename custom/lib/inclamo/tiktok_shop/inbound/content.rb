# frozen_string_literal: true

module Inclamo
  module TiktokShop
    module Inbound
      # What one TikTok Shop message shows in the helpdesk (capability
      # tiktok-shop-channel), read from its `type` and its `content`, the JSON
      # string the New message webhook and Get Conversation Messages carry
      # ("Message Types"):
      #
      # - TEXT, and the system's ALLOCATED_SERVICE, NOTIFICATION,
      #   BUYER_ENTER_FROM_TRANSFER and OTHER: their `content` text;
      # - IMAGE and EMOTICONS: the picture at `url`, kept as an attachment;
      # - PRODUCT_CARD and BUYER_ENTER_FROM_PRODUCT: a line naming the TikTok
      #   product, and the card attribute of a product (Mapping.card_attributes);
      # - ORDER_CARD, BUYER_ENTER_FROM_ORDER, LOGISTICS_CARD and
      #   RETURN_REFUND_CARD: a line naming the TikTok order, and the card
      #   attribute of that order, so the order beside the chat can open it;
      # - COUPON_CARD: a line naming the coupon;
      # - VIDEO: a line saying the video is watched in TikTok Shop Seller
      #   Center; videos are not copied;
      # - anything else, or a message without what its type needs: a line
      #   saying the message is seen in Seller Center.
      #
      # The lines are in the account's language (inclamo.tiktok_shop.inbound).
      # Nothing here reaches TikTok or the network.
      class Content
        TEXT_TYPES = %w[TEXT ALLOCATED_SERVICE NOTIFICATION BUYER_ENTER_FROM_TRANSFER OTHER].freeze
        IMAGE_TYPES = %w[IMAGE EMOTICONS].freeze
        # The line of each card type, and the id it names.
        CARD_LINES = {
          'PRODUCT_CARD' => %w[product_card product_id],
          'BUYER_ENTER_FROM_PRODUCT' => %w[buyer_enter_from_product product_id],
          'ORDER_CARD' => %w[order_card order_id],
          'BUYER_ENTER_FROM_ORDER' => %w[buyer_enter_from_order order_id],
          'LOGISTICS_CARD' => %w[logistics_card order_id],
          'RETURN_REFUND_CARD' => %w[return_refund_card order_id],
          'COUPON_CARD' => %w[coupon_card coupon_id]
        }.freeze
        # The card attribute (Mapping::CARD_TYPES) of the cards that name a
        # product or an order.
        CARD_TYPES = {
          'PRODUCT_CARD' => 'product', 'BUYER_ENTER_FROM_PRODUCT' => 'product',
          'ORDER_CARD' => 'order', 'BUYER_ENTER_FROM_ORDER' => 'order', 'LOGISTICS_CARD' => 'order', 'RETURN_REFUND_CARD' => 'order'
        }.freeze

        attr_reader :type

        def initialize(type, content)
          @type = type.to_s
          @fields = parse(content)
        end

        # The text the message shows, or nil when it shows only a picture.
        def text(locale)
          if TEXT_TYPES.include?(@type) then @fields['content'].to_s.presence || line('unsupported', locale)
          elsif IMAGE_TYPES.include?(@type) then image_url ? nil : line('unsupported', locale)
          elsif @type == 'VIDEO' then line('video', locale)
          else card_line(locale) || line('unsupported', locale)
          end
        end

        # The address of the picture of an image message: https only.
        def image_url
          return unless IMAGE_TYPES.include?(@type)

          url = @fields['url'].to_s
          url if url.start_with?('https://')
        end

        # The line shown in place of a picture that could not be copied.
        def image_unavailable(locale)
          line('image_unavailable', locale)
        end

        # What the message says, as a send of ours records it
        # (Inclamo::TiktokShopMessageKey.fingerprint).
        def fingerprint
          Inclamo::TiktokShopMessageKey.fingerprint(@type, @fields)
        end

        # [card type, id] for Mapping.card_attributes, or nil.
        def card
          type = CARD_TYPES[@type]
          id = type && id_of(CARD_LINES[@type].last)
          [type, id] if id
        end

        private

        def parse(content)
          value = content.is_a?(String) ? JSON.parse(content) : content
          value.is_a?(Hash) ? value.stringify_keys : {}
        rescue JSON::ParserError
          {}
        end

        def id_of(field)
          value = @fields[field].to_s
          value if Mapping.valid_id?(value)
        end

        def card_line(locale)
          key, field = CARD_LINES[@type]
          id = key && id_of(field)
          line(key, locale, id: id) if id
        end

        def line(key, locale, **values)
          I18n.t("inclamo.tiktok_shop.inbound.#{key}", locale: locale, **values)
        end
      end
    end
  end
end
