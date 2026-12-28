# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Where TikTok Shop's ids live in Chatwoot (capability
    # tiktok-shop-channel). The one place that writes or reads them: every
    # other part of the channel goes through these methods.
    #
    # - A connected shop has one API inbox (Inclamo::TiktokShopConnection#inbox).
    #   It has no webhook URL: the helpdesk itself sends its replies to TikTok.
    # - A buyer is one contact per inbox; the contact inbox's source_id is
    #   TikTok's buyer user id (the id orders name), unique per inbox.
    # - A TikTok conversation is one Chatwoot conversation of that inbox. Its
    #   additional_attributes keep the TikTok conversation id, the shop id and
    #   the buyer's ids; its custom_attributes carry inclamo_channel =
    #   "tiktok_shop" from creation, for the AI service and the merchant's
    #   rules. Whether a conversation is TikTok Shop's is decided by its inbox,
    #   not by that editable attribute. A member may give additional_attributes
    #   when creating a conversation through Chatwoot's API, so the ids there
    #   are believed only beside what the helpdesk alone writes: the
    #   conversation's identifier (the TikTok conversation id) and its contact
    #   inbox's source_id (the buyer id).
    # - A product or order card is a message whose content_attributes hold
    #   "inclamo_tiktok_card" => { "type" => "product" | "order", "id" => "..." }.
    #   A card to send to the buyer also holds a "proof": made only by the
    #   helpdesk once Cards has checked the card for that conversation, so a
    #   card attribute set through Chatwoot's own message API is never sent.
    module Mapping
      CONVERSATION_ID = 'tiktok_conversation_id'
      SHOP_ID = 'tiktok_shop_id'
      BUYER_USER_ID = 'tiktok_buyer_user_id'
      BUYER_IM_USER_ID = 'tiktok_buyer_im_user_id'
      CHANNEL_ATTRIBUTE = 'inclamo_channel'
      CARD_ATTRIBUTE = 'inclamo_tiktok_card'
      CARD_TYPES = %w[product order].freeze
      CARD_PROOF_PURPOSE = 'inclamo-tiktok-shop-card'
      ID_FORMAT = /\A[A-Za-z0-9_-]{1,64}\z/
      # TikTok's order and product ids: numbers.
      NUMBER_FORMAT = /\A\d{1,32}\z/

      module_function

      # --- inbox ----------------------------------------------------------

      # The API inbox of a newly connected shop, named after it. The caller
      # saves it on the connection.
      def create_inbox!(connection, name: nil)
        account = connection.account
        channel = Channel::Api.create!(account: account, hmac_mandatory: true,
                                       additional_attributes: { CHANNEL_ATTRIBUTE => CHANNEL })
        account.inboxes.create!(name: (name.presence || connection.shop_name.presence || connection.shop_id).to_s.first(255), channel: channel)
      end

      # Whether the inbox carries a TikTok Shop, connected now or before.
      def tiktok_inbox?(inbox)
        return false unless inbox
        return false unless inbox.channel_type == 'Channel::Api'

        Inclamo::TiktokShopConnection.exists?(inbox_id: inbox.id)
      end

      # The connection of a TikTok Shop inbox, whatever its status, or nil.
      def connection_for(inbox)
        return unless inbox && inbox.channel_type == 'Channel::Api'

        Inclamo::TiktokShopConnection.find_by(inbox_id: inbox.id)
      end

      # The connection TikTok means by a shop id, while it is connected.
      def connection_for_shop(shop_id)
        Inclamo::TiktokShopConnection.active_for_shop(shop_id)
      end

      # --- conversation ---------------------------------------------------

      def tiktok_conversation?(conversation)
        conversation.present? && tiktok_inbox?(conversation.inbox)
      end

      # The TikTok conversation this conversation's messages come from and its
      # replies go to. Answered only when it is the id the helpdesk made the
      # conversation for, so a conversation a member made with another id
      # reaches no chat of the shop.
      def tiktok_conversation_id(conversation)
        return unless tiktok_conversation?(conversation)

        id = conversation.additional_attributes.to_h[CONVERSATION_ID].presence
        id if id && id == conversation.identifier
      end

      # TikTok's buyer user id of the conversation: the one its orders name.
      # Answered only when it is the id the conversation's contact was made
      # for, in a conversation the helpdesk made, so an edited attribute cannot
      # open another buyer's orders.
      def buyer_user_id(conversation)
        return unless tiktok_conversation_id(conversation)

        id = conversation.additional_attributes.to_h[BUYER_USER_ID].presence
        id if id && id == conversation.contact_inbox&.source_id
      end

      def buyer_im_user_id(conversation)
        return unless tiktok_conversation?(conversation)

        conversation.additional_attributes.to_h[BUYER_IM_USER_ID].presence
      end

      # The newest Chatwoot conversation the helpdesk made for a TikTok
      # conversation, or nil.
      def conversation_for(connection, tiktok_conversation_id)
        return unless connection.inbox_id && valid_id?(tiktok_conversation_id)

        Conversation.where(account_id: connection.account_id, inbox_id: connection.inbox_id, identifier: tiktok_conversation_id.to_s)
                    .order(id: :desc).first
      end

      # The Chatwoot conversation of a TikTok conversation, made with its
      # buyer's contact when there is none. One at a time per shop: two
      # deliveries of the first message of a conversation make one.
      #
      # buyer: { user_id:, im_user_id:, nickname:, avatar_url: } from the
      # conversation's BUYER participant (TikTok's conversation detail).
      def find_or_create_conversation!(connection, tiktok_conversation_id:, buyer:)
        raise ArgumentError, 'invalid TikTok conversation id' unless valid_id?(tiktok_conversation_id)
        raise ArgumentError, 'the connection has no inbox' unless connection.inbox_id

        connection.with_lock do
          conversation_for(connection, tiktok_conversation_id) || create_conversation!(connection, tiktok_conversation_id, buyer)
        end
      end

      # --- contact --------------------------------------------------------

      # The contact inbox of a buyer, made with the contact when there is none.
      def contact_inbox_for!(connection, buyer)
        buyer_id = buyer[:user_id].to_s
        raise ArgumentError, 'invalid TikTok buyer id' unless valid_id?(buyer_id)

        existing = ContactInbox.find_by(inbox_id: connection.inbox_id, source_id: buyer_id)
        return existing if existing

        account = connection.account
        contact = account.contacts.create!(name: buyer_name(account, buyer[:nickname]))
        contact_inbox = ContactInbox.create!(contact: contact, inbox_id: connection.inbox_id, source_id: buyer_id)
        Avatar::AvatarFromUrlJob.perform_later(contact, buyer[:avatar_url]) if buyer[:avatar_url].to_s.start_with?('https://')
        contact_inbox
      end

      def buyer_name(account, nickname)
        nickname.to_s.strip.first(255).presence || I18n.t('inclamo.tiktok_shop.buyer_name', locale: locale(account))
      end

      # --- cards ----------------------------------------------------------

      # The content_attributes of a message that sends a card.
      def card_attributes(type, id)
        raise ArgumentError, "unknown card type #{type.inspect}" unless CARD_TYPES.include?(type.to_s)
        raise ArgumentError, 'invalid card id' unless valid_id?(id)

        { CARD_ATTRIBUTE => { 'type' => type.to_s, 'id' => id.to_s } }
      end

      # The content_attributes of a card the helpdesk has checked for
      # `conversation` (Inclamo::TiktokShop::Cards): the card with its proof.
      def checked_card_attributes(type, id, conversation)
        attributes = card_attributes(type, id)
        attributes[CARD_ATTRIBUTE]['proof'] = card_proof(conversation.id, type.to_s, id.to_s)
        attributes
      end

      # { "type" => ..., "id" => ... } of a card message, or nil.
      def card(message)
        value = card_value(message)
        value.slice('type', 'id') if value && CARD_TYPES.include?(value['type']) && valid_id?(value['id'])
      end

      # The card of a message only when the helpdesk checked it for the
      # message's own conversation (its proof matches), or nil.
      def checked_card(message)
        found = card(message)
        proof = card_value(message)&.dig('proof')
        return unless found && proof.is_a?(String) && message.conversation_id

        expected = card_proof(message.conversation_id, found['type'], found['id'])
        found if ActiveSupport::SecurityUtils.secure_compare(proof, expected)
      end

      def card_value(message)
        value = message&.content_attributes.to_h[CARD_ATTRIBUTE]
        value.to_h.stringify_keys if value.is_a?(Hash)
      end

      # An HMAC over the conversation and the card, with a key derived from
      # the installation's secret.
      def card_proof(conversation_id, type, id)
        key = Rails.application.key_generator.generate_key(CARD_PROOF_PURPOSE, 32)
        OpenSSL::HMAC.hexdigest('SHA256', key, "#{conversation_id}:#{type}:#{id}")
      end

      def valid_id?(value)
        value.to_s.match?(ID_FORMAT)
      end

      # Whether TikTok could have an order or a product under this id: nothing
      # else is asked for, so a refusal is never about how the id was written.
      def number?(value)
        value.to_s.match?(NUMBER_FORMAT)
      end

      # The account's language when the overlay has the words in it, else English.
      def locale(account)
        code = account&.locale.to_s.tr('-', '_')
        [code, code.split('_').first].uniq.each do |one|
          next if one.blank? || I18n.available_locales.exclude?(one.to_sym)
          return one.to_sym if I18n.exists?('inclamo.tiktok_shop.buyer_name', one.to_sym)
        end
        :en
      end

      def create_conversation!(connection, tiktok_conversation_id, buyer)
        contact_inbox = contact_inbox_for!(connection, buyer)
        Conversation.create!(
          account_id: connection.account_id, inbox_id: connection.inbox_id,
          contact_id: contact_inbox.contact_id, contact_inbox_id: contact_inbox.id, identifier: tiktok_conversation_id.to_s,
          additional_attributes: {
            CONVERSATION_ID => tiktok_conversation_id.to_s, SHOP_ID => connection.shop_id.to_s,
            BUYER_USER_ID => contact_inbox.source_id, BUYER_IM_USER_ID => buyer[:im_user_id].to_s.presence
          }.compact,
          custom_attributes: { CHANNEL_ATTRIBUTE => CHANNEL }
        )
      end
      private_class_method :create_conversation!
    end
  end
end
