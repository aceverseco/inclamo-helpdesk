# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Sends a reply of a TikTok Shop conversation to the buyer (capability
    # tiktok-shop-channel, "A reply leaves within TikTok Shop's message rules").
    # A channel send service of Chatwoot's, run by SendReplyJob through
    # SendReplyRouting: a reply leaves when it is created, after Chatwoot's
    # wait for its attachments, and again on the dashboard's Retry. Chatwoot's
    # checks still hold: private notes, incoming messages and messages with a
    # source id (brought in from TikTok) are never sent.
    #
    # What leaves, each by its own Send Message call:
    # - a card message (Mapping.checked_card): its PRODUCT_CARD or ORDER_CARD
    #   only, by id; the message's text is the dashboard's label of the card;
    # - any other message: its text through Text (no markdown, no links or
    #   contact details, messages of at most 2,000 characters split between
    #   sentences), then each image, uploaded first and sent as IMAGE.
    # A reply that has nothing left once links are taken out, an attachment
    # TikTok Shop cannot take, or a kind of message it cannot show is marked
    # failed with the reason, and nothing of it is sent. When a person's reply
    # leaves without something they wrote, a private note under it tells the
    # team what kind of thing was removed, once per reply.
    #
    # Right before a person's or the AI agent's reply leaves, the buyer's
    # messages are marked as read in TikTok: one call each time the reply is
    # sent (a Retry too), however many messages it leaves as, and none when the
    # buyer wrote nothing since the last such reply. Whatever comes of it, the
    # reply leaves.
    #
    # The sender role: ROBOT for the AI agent (any bot), CUSTOMER_SERVICE for a
    # person, SYSTEM for a message no one wrote (an automation, a greeting).
    #
    # Before each call a pending key (Inclamo::TiktokShopMessageKey) says a send
    # of ours is in flight, and what it says, so that its echo on the webhook
    # is not taken for the buyer's or for a person's in Seller Center, even
    # when TikTok's answer never comes; once TikTok names the message its id
    # is kept on that key, and when every part has left the last one's id
    # becomes the Chatwoot message's source_id. A part TikTok refuses marks
    # the message failed with TikTok's reason and stops the rest; Retry sends
    # only the parts that have not left, as the message's sent keys count them.
    # A part whose outcome TikTok never told is first looked for on TikTok
    # (EarlierSends); while nobody can say whether it arrived, Retry sends
    # nothing and says so.
    class SendService < ::Base::SendOnChannelService
      # Upload Buyer Messages Image: jpg, gif, webp or png, at most 10 MB.
      IMAGE_TYPES = %w[image/jpeg image/png image/gif image/webp].freeze
      IMAGE_SIZE_LIMIT = 10.megabytes
      CARD_MESSAGE_TYPES = { 'product' => 'PRODUCT_CARD', 'order' => 'ORDER_CARD' }.freeze
      CARD_FIELDS = { 'product' => 'product_id', 'order' => 'order_id' }.freeze
      REASON_LIMIT = 500
      # Marking the buyer's messages as read holds the reply up: connecting and
      # TikTok's answer get this long each, less than the reply's own calls.
      READ_TIME_LIMIT = 2 # seconds
      # On the message, once the team was told: the kinds of what its buyer did not get (Text::KINDS).
      REMOVED_ATTRIBUTE = 'inclamo_tiktok_removed'

      # A reply that cannot leave as it is.
      class Unsendable < StandardError; end

      private

      def channel_class
        ::Channel::Api
      end

      # Besides Chatwoot's checks, a message the helpdesk took in from TikTok
      # (kept as outgoing when a person wrote it in Seller Center) never goes back.
      def invalid_message?
        super || from_tiktok?
      end

      def from_tiktok?
        message.content_attributes.to_h['external_echo'].present? ||
          Inclamo::TiktokShopMessageKey.where(chatwoot_message_id: message.id, kind: 'received').exists?
      end

      def perform_reply
        send_reply
        note_what_was_removed if @sent.to_i.positive?
      end

      def send_reply
        @connection = Mapping.connection_for(inbox)
        raise Unsendable, words(:not_connected) unless @connection&.connected?

        @tiktok_conversation_id = Mapping.tiktok_conversation_id(conversation)
        raise Unsendable, words(:no_conversation) unless Mapping.valid_id?(@tiktok_conversation_id)

        @parts = parts_of_message
        # Before anything about an earlier attempt is settled: its echo may
        # arrive while this call waits for TikTok.
        @sent = sent_keys.count
        mark_read if @sent < @parts.size
        settle_earlier_sends
        @sent = sent_keys.count
        send_parts
      rescue Unsendable => e
        failed(e.message)
      rescue Error => e
        log(e)
        failed(reason_for(e))
      rescue StandardError => e
        log(e)
        failed(words(:unexpected))
      end

      def send_parts
        remaining = @parts.drop(@sent)
        client = Client.for_connection(@connection) if remaining.any?
        last_id = nil
        remaining.each do |part|
          last_id = deliver(client, part)
          @sent += 1
        end
        last_id ||= sent_keys.order(:id).last&.message_id
        message.update!(source_id: last_id) if last_id.present?
      end

      # Best effort. A token TikTok refuses here says nothing new about the
      # shop: the reply's own send meets the same answer.
      def mark_read
        return if sender_role == TiktokShop::ROLE_SYSTEM || !unread?

        Client.for_connection(@connection, time_limit: READ_TIME_LIMIT).mark_messages_read(@tiktok_conversation_id)
      rescue StandardError => e
        log(e, "goes out without the buyer's messages marked as read")
      end

      # Whether the buyer wrote since the last reply of a person or the AI
      # agent that left: that reply marked what was there before it.
      def unread?
        newest = conversation.messages.incoming.maximum(:id)
        return false unless newest

        conversation.messages.outgoing.where('messages.id > ?', newest).where.not(sender_id: nil).where.not(source_id: nil).none?
      end

      # --- what leaves ----------------------------------------------------

      def parts_of_message
        card = card_part
        return [card] if card

        raise Unsendable, words(:unsupported_content) unless message.content_type.to_s == 'text'

        texts = Text.messages(message.content.to_s).map { |text| { type: 'TEXT', content: { 'content' => text } } }
        images = message.attachments.order(:id).map { |attachment| image_part(attachment) }
        raise Unsendable, words(:nothing_left) if texts.empty? && (message.content.to_s.strip.present? || images.empty?)

        texts + images
      end

      # Only a card the helpdesk checked for this conversation (Cards): one set
      # through Chatwoot's own message API names an order or a product no one
      # checked, and is not sent.
      def card_part
        return unless message.content_attributes.to_h.key?(Mapping::CARD_ATTRIBUTE)

        raise Unsendable, words(:unsupported_content) unless Mapping.card(message) && message.attachments.empty?

        card = Mapping.checked_card(message)
        raise Unsendable, words(:card_not_checked) unless card

        { type: CARD_MESSAGE_TYPES.fetch(card['type']), content: { CARD_FIELDS.fetch(card['type']) => card['id'] } }
      end

      def image_part(attachment)
        file = attachment.file
        sendable = attachment.image? && file.attached? && IMAGE_TYPES.include?(file.content_type) && file.byte_size <= IMAGE_SIZE_LIMIT
        raise Unsendable, words(:unsupported_attachment) unless sendable

        { type: 'IMAGE', image: attachment }
      end

      # --- sending --------------------------------------------------------

      # One part to TikTok; answers TikTok's id of the message.
      def deliver(client, part)
        content = part[:image] ? uploaded(client, part[:image]) : part[:content]
        key = Inclamo::TiktokShopMessageKey.begin_send!(shop_id: @connection.shop_id, tiktok_conversation_id: @tiktok_conversation_id,
                                                        chatwoot_message_id: message.id,
                                                        fingerprint: Inclamo::TiktokShopMessageKey.fingerprint(part[:type], content))
        message_id = send_message(client, key, part[:type], content)
        record_sent(key, message_id)
        message_id
      end

      # A refused send leaves nothing in flight, so its pending key goes. When
      # TikTok may have taken it (a timeout, an answer that could not be read)
      # the key stays until its outcome is known, so that a late echo still
      # claims it (Inbound::Receive), or the next attempt finds it on TikTok
      # (EarlierSends), and that part counts as sent.
      def send_message(client, key, type, content)
        data = client.send_message(@tiktok_conversation_id, type: type, content: content, sender_role: sender_role)
        message_id = data['message_id'].to_s
        raise Error::InvalidResponse, 'TikTok Shop did not name the message it took' unless Mapping.valid_id?(message_id)

        message_id
      rescue Error => e
        key.destroy! unless e.outcome_unknown?
        raise
      end

      # The echo of the send may have come back on the webhook and been
      # claimed before TikTok's answer reached us: that key then becomes ours.
      def record_sent(key, message_id)
        key.mark_sent!(message_id)
      rescue ActiveRecord::RecordNotUnique
        key.destroy!
        Inclamo::TiktokShopMessageKey.for_shop(@connection.shop_id)
                                     .where(message_id: message_id, kind: 'received', chatwoot_message_id: nil)
                                     .update_all(kind: 'sent', chatwoot_message_id: message.id, updated_at: Time.current)
      end

      def uploaded(client, attachment)
        file = attachment.file
        data = client.upload_image(file.download, filename: file.filename.to_s, content_type: file.content_type)
        raise Error::InvalidResponse, 'TikTok Shop did not give the address of the uploaded image' if data['url'].blank?

        { 'url' => data['url'], 'width' => data['width'], 'height' => data['height'] }
      end

      def sender_role
        case message.sender
        when ::User then TiktokShop::SENDER_ROLE_PERSON
        when nil then TiktokShop::ROLE_SYSTEM
        else TiktokShop::SENDER_ROLE_AGENT
        end
      end

      def sent_keys
        Inclamo::TiktokShopMessageKey.where(chatwoot_message_id: message.id, kind: 'sent')
      end

      # What an earlier attempt at this message sent without learning the
      # outcome is known afterwards, or nothing more is sent.
      def settle_earlier_sends
        EarlierSends.new(@connection, @tiktok_conversation_id, message).settle! { |key, message_id| record_sent(key, message_id) }
      rescue EarlierSends::Unsettled, Error => e
        log(e, 'was not sent again')
        raise Unsendable, words(:earlier_outcome_unknown)
      end

      # --- what the buyer did not get --------------------------------------

      # The dashboard shows a reply as it was written. When a person's reply
      # left without a link or a contact detail, the team reads which kinds in
      # a private note under it: never the thing itself, there or in the log.
      # Once per reply, however often it is retried; the reply has left whatever
      # comes of the note.
      def note_what_was_removed
        return unless message.sender.is_a?(::User) && Mapping.card(message).nil?
        return if message.additional_attributes.to_h.key?(REMOVED_ATTRIBUTE)

        kinds = Text.removed(message.content.to_s)
        return if kinds.empty?

        ActiveRecord::Base.transaction do
          message.update!(additional_attributes: message.additional_attributes.to_h.merge(REMOVED_ATTRIBUTE => kinds.map(&:to_s)))
          note = ActionController::Parameters.new(content: removed_words(kinds), private: true, content_attributes: { in_reply_to: message.id })
          ::Messages::MessageBuilder.new(nil, conversation, note).perform
        end
      rescue StandardError => e
        log(e, 'left, but the team was not told what was removed from it')
      end

      def removed_words(kinds)
        locale = Mapping.locale(message.account)
        names = kinds.map { |kind| I18n.t("inclamo.tiktok_shop.removed.#{kind}", locale: locale) }
        I18n.t('inclamo.tiktok_shop.removed.note', locale: locale, kinds: names.join(', '))
      end

      # --- failure --------------------------------------------------------

      def failed(reason)
        reason = [reason, partly_sent].compact.join(' ')
        ::Messages::StatusUpdateService.new(message, 'failed', reason.first(REASON_LIMIT)).perform
      end

      def partly_sent
        return unless @parts && @parts.size > 1 && @sent.to_i.positive?

        words(:partly_sent, sent: @sent, total: @parts.size)
      end

      def reason_for(error)
        key = case error
              when Error::ConversationClosed then :conversation_closed
              when Error::Throttled then :throttled
              when Error::Unauthorized then :unauthorized
              when Error::NotConfigured then :not_configured
              when Error::Unreachable then :unreachable
              else error.outcome_unknown? ? :outcome_unknown : :refused
              end
        words(key, reason: error.message.to_s.first(300))
      end

      def words(key, **options)
        I18n.t("inclamo.tiktok_shop.send_errors.#{key}", locale: Mapping.locale(message.account), **options)
      end

      # Never the reply's text or a token: the error's class and TikTok's code.
      def log(error, outcome = 'was not sent')
        code = error.respond_to?(:code) ? error.code : nil
        Rails.logger.warn("[inclamo] TikTok Shop reply #{message.id} #{outcome}: #{error.class}#{" (#{code})" if code}")
      end
    end
  end
end
