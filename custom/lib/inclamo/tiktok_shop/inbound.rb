# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # What TikTok Shop sends the helpdesk (capability tiktok-shop-channel):
    # the webhook's notifications, once Inclamo::TiktokShop::WebhooksController
    # has checked their signature, and the messages the reconcile job reads
    # back. A notification names its shop by `shop_id`; one of a shop that is
    # not connected is left alone.
    #
    # - New message (14): the message, through Receive.
    # - New conversation (13), sent when a customer service agent joins or
    #   leaves a conversation: TikTok advises reading the conversation again,
    #   so its newest messages go through Sync.
    # - Seller deauthorization (6): the connection is revoked
    #   (Inclamo::TiktokShopConnection#revoke!: the tokens are erased, the inbox
    #   stops, the AI agent's conversations go to the team) once TikTok
    #   confirms that the token no longer reaches the shop. A token TikTok
    #   refuses may only have run out, so it is renewed first and TikTok is
    #   asked again; a refused renewal stops the shop by itself (TokenRenewal).
    # - Upcoming authorization expiration (7): the connection keeps working
    #   and says, in its last_error, that the seller has to authorize again.
    # - Any other type: ignored.
    #
    # TikTok's webhook overview names the event types but does not publish
    # the numbers of the two authorization events, and advises against
    # relying on the number alone. So a deauthorization erases nothing before
    # Get Authorized Shops confirms it, and an expiration only sets a warning.
    module Inbound
      NEW_CONVERSATION = 13
      NEW_MESSAGE = 14
      SELLER_DEAUTHORIZATION = 6
      UPCOMING_AUTHORIZATION_EXPIRATION = 7

      # The connection's last_error while its authorization runs out soon.
      AUTHORIZATION_EXPIRING = 'authorization_expiring'

      module_function

      # One notification as TikTok sent it (string keys). Answers what became
      # of it, for the job and the logs: :in_flight asks to look again shortly.
      def notification(payload)
        payload = payload.to_h.deep_stringify_keys
        connection = connection_of(payload)
        return :unknown_shop unless connection

        data = payload['data'].is_a?(Hash) ? payload['data'] : {}
        case payload['type'].to_i
        when NEW_MESSAGE then new_message(connection, data, payload['tts_notification_id'])
        when NEW_CONVERSATION then new_conversation(connection, data)
        when SELLER_DEAUTHORIZATION then deauthorized(connection)
        when UPCOMING_AUTHORIZATION_EXPIRATION then expiring(connection)
        else :ignored
        end
      end

      def connection_of(payload)
        shop_id = payload['shop_id'].to_s
        connection = Mapping.connection_for_shop(shop_id) if Mapping.valid_id?(shop_id)
        Rails.logger.info("[inclamo tiktok shop] notification #{payload['type'].to_i} for shop #{shop_id}, not connected here") unless connection
        connection
      end

      def new_message(connection, data, notification_id)
        return :stopped unless connection.inbox_id

        Receive.new(connection, data, tiktok_conversation_id: data['conversation_id'], notification_id: notification_id).call
      end

      def new_conversation(connection, data)
        return :stopped unless connection.inbox_id
        return :invalid unless Mapping.valid_id?(data['conversation_id'])

        Sync.new(connection).conversation(data['conversation_id'].to_s)
      end

      # The conversation's buyer, from Get Conversation.
      def buyer(client, tiktok_conversation_id)
        participants = client.conversation(tiktok_conversation_id).to_h.dig('conversation', 'participants')
        buyer_of(participants) || raise(Error::InvalidResponse, "TikTok named no buyer for conversation #{tiktok_conversation_id}")
      end

      # The BUYER participant of a conversation (Get Conversation, Get
      # Conversations), as Mapping.find_or_create_conversation! takes it, or
      # nil. Nothing else of the buyer is kept.
      def buyer_of(participants)
        participant = Array(participants).find { |one| one.is_a?(Hash) && one['role'] == ROLE_BUYER }
        return unless participant && Mapping.valid_id?(participant['user_id'])

        { user_id: participant['user_id'].to_s, im_user_id: participant['im_user_id'].to_s.presence,
          nickname: participant['nickname'].to_s, avatar_url: participant['avatar'].to_s.presence }
      end

      def deauthorized(connection)
        listed = listed?(connection)
        listed = listed_after_renewal?(connection) if listed.nil?
        return :revoked unless connection.connected?

        if listed
          Rails.logger.warn("[inclamo tiktok shop] deauthorization of shop #{connection.shop_id} not confirmed by TikTok; the connection stays")
          return :not_confirmed
        end

        connection.revoke!('seller_deauthorization')
        :revoked
      end

      # Whether TikTok still lists the shop for the connection's token; nil
      # when TikTok refuses the token. TikTok not answering is no answer, and
      # the job tries again.
      def listed?(connection)
        shops = Client.for_connection(connection).authorized_shops.to_h['shops']
        Array(shops).any? { |shop| shop.is_a?(Hash) && shop['id'].to_s == connection.shop_id }
      rescue Error::Unauthorized
        nil
      rescue Error::NotConfigured
        false
      end

      # The token renewed, then TikTok asked again: a token refused once more
      # confirms the deauthorization, and so does a refused renewal: the
      # connection then keeps the seller's cancellation as its reason. A
      # renewal that stopped the shop leaves nothing to ask; one that could not
      # be made now is tried again.
      def listed_after_renewal?(connection)
        case TokenRenewal.call(connection, force: true, refused: 'seller_deauthorization')
        when :renewed then listed?(connection) || false
        when :stopped then false
        else raise Error::Unavailable, 'the access token could not be renewed to confirm the deauthorization'
        end
      end

      def expiring(connection)
        connection.update!(last_error: AUTHORIZATION_EXPIRING) if connection.last_error.blank?
        :expiring
      end
    end
  end
end
