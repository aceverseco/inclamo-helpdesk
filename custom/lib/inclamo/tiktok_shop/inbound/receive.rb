# frozen_string_literal: true

module Inclamo
  module TiktokShop
    module Inbound
      # One TikTok Shop message into the shop's inbox (capability
      # tiktok-shop-channel), from the New message webhook or from Get
      # Conversation Messages. Each message is taken once: the shop's message
      # keys (Inclamo::TiktokShopMessageKey) hold every message id the helpdesk
      # received or sent, and a message is taken under a lock of its TikTok
      # conversation, checked and recorded in the same transaction as the
      # Chatwoot message it becomes.
      #
      # By TikTok's sender role:
      #
      # - BUYER: an incoming message of the buyer's contact;
      # - CUSTOMER_SERVICE, not sent by the helpdesk: a person of the shop in
      #   Seller Center. An outgoing message of the shop (Chatwoot's external
      #   echo, as for a reply made in Messenger's own app), and a Pending
      #   conversation is handed to the team as Chatwoot's bot_handoff! does;
      # - SHOP (the shop's auto-replies) and ROBOT (TikTok's chatbot): an
      #   outgoing message of the shop, without a hand-over;
      # - SYSTEM, or a role TikTok may add later: an activity line, without a
      #   hand-over.
      #
      # A message the helpdesk sent comes back on the webhook with the role it
      # was sent with (ROBOT for the AI agent, CUSTOMER_SERVICE for a person,
      # SYSTEM for one no one wrote: SendService),
      # sometimes before the send call has returned, or after a send whose
      # answer never came (a timeout). Its id is then not known, but the
      # send's pending key is, with what the send said: a message in a sent
      # role that says the same claims that key (within ECHO_WINDOW) and is
      # dropped. Any other such message, while a send of the conversation is
      # in flight, is left for a moment (`:in_flight`) and looked at again,
      # and once the send has returned its id is known and it is dropped.
      # Nothing the helpdesk sent ever becomes an incoming message.
      #
      # A message TikTok marks invisible (is_visible false, a rating request
      # for instance) is taken and not shown. A TikTok conversation becomes a
      # Chatwoot conversation with the first message of the buyer or of a
      # person of the shop (Mapping.find_or_create_conversation!, which marks
      # it inclamo_channel = "tiktok_shop" and starts it Pending where the AI
      # agent serves the inbox, as Chatwoot starts every conversation of an
      # inbox with an active bot); an auto-reply or a system line before that
      # is taken and not shown. The buyer's contact holds TikTok's nickname,
      # avatar and user id only.
      class Receive
        # How long a send of ours counts as in flight: the send's own calls
        # (an image upload, then the message) are each limited to
        # Client::DEFAULT_TIME_LIMIT seconds.
        IN_FLIGHT = 60.seconds
        # How long a send of ours whose answer never came still claims its
        # echo: as long as the reconcile job reads messages back.
        ECHO_WINDOW = 24.hours
        # The roles the helpdesk sends with (SendService#sender_role): a message
        # in them may be ours.
        SENT_ROLES = [SENDER_ROLE_AGENT, SENDER_ROLE_PERSON, ROLE_SYSTEM].freeze
        # The roles whose message opens a conversation in the helpdesk.
        OPENING_ROLES = [ROLE_BUYER, ROLE_CUSTOMER_SERVICE].freeze
        OUTGOING_ROLES = [ROLE_CUSTOMER_SERVICE, ROLE_SHOP, ROLE_ROBOT].freeze
        IMAGE_EXTENSIONS = { 'image/jpeg' => '.jpg', 'image/png' => '.png', 'image/gif' => '.gif', 'image/webp' => '.webp' }.freeze

        # `message` is TikTok's message object (string keys): the webhook's
        # `data`, or one of Get Conversation Messages' `messages`. `buyer`, when
        # the caller has it, is the conversation's BUYER participant as
        # Inbound.buyer_of makes it; without it TikTok is asked when a new
        # conversation needs its buyer.
        def initialize(connection, message, tiktok_conversation_id:, notification_id: nil, buyer: nil, client: nil)
          @connection = connection
          @message = message.to_h.stringify_keys
          @conversation_id = tiktok_conversation_id.to_s
          @notification_id = notification_id.presence&.to_s
          @buyer = buyer
          @client = client
          @id = (@message['message_id'] || @message['id']).to_s
          @role = @message['sender'].is_a?(Hash) ? @message['sender']['role'].to_s : ''
          @content = Content.new(@message['type'], @message['content'])
        end

        # What became of the message:
        #   :created      shown in the conversation
        #   :known        taken before, or sent by the helpdesk
        #   :in_flight    may be the echo of a send still in flight: try again shortly
        #   :hidden       TikTok marks it invisible: taken, not shown
        #   :not_opening  an auto-reply or system line before the conversation exists: taken, not shown
        #   :stopped      the shop is no longer connected
        #   :invalid      without a usable message or conversation id
        def call
          return :invalid unless Mapping.valid_id?(@id) && Mapping.valid_id?(@conversation_id)
          return :known if seen? || echo_of_ours?
          return :in_flight if send_in_flight?

          prepare
          result = ActiveRecord::Base.transaction do
            lock_conversation!
            take
          end
          @handed_over&.dispatch_bot_handoff_event
          result
        ensure
          # The attachment was stored when the transaction committed.
          @download&.dig(:file)&.close!
        end

        private

        # The slow part, before any lock: TikTok's buyer for a new
        # conversation, and the picture of an image.
        def prepare
          return unless visible?

          @conversation = Mapping.conversation_for(@connection, @conversation_id)
          @buyer ||= Inbound.buyer(client, @conversation_id) if @conversation.nil? && OPENING_ROLES.include?(@role)
          @download = download(@content.image_url) if @content.image_url && message_type != :activity && (@conversation || @buyer)
        end

        # Inside the transaction, under the lock: everything is read again.
        def take
          @connection.reload
          return :stopped unless @connection.connected? && @connection.inbox_id
          return :known if seen? || echo_of_ours?
          return :in_flight if send_in_flight?

          key = Inclamo::TiktokShopMessageKey.create!(shop_id: shop_id, message_id: @id, notification_id: @notification_id,
                                                       tiktok_conversation_id: @conversation_id, kind: 'received')
          return :hidden unless visible?

          conversation = Mapping.conversation_for(@connection, @conversation_id)
          conversation ||= Mapping.find_or_create_conversation!(@connection, tiktok_conversation_id: @conversation_id, buyer: @buyer) if @buyer
          return :not_opening unless conversation

          conversation = hand_over(conversation) if @role == ROLE_CUSTOMER_SERVICE
          key.update!(chatwoot_message_id: create_message(conversation).id)
          :created
        end

        def shop_id
          @connection.shop_id
        end

        def visible?
          @message['is_visible'] != false
        end

        def seen?
          keys = Inclamo::TiktokShopMessageKey.for_shop(shop_id)
          keys.exists?(message_id: @id) || (@notification_id.present? && keys.exists?(notification_id: @notification_id))
        end

        # The echo of a send of ours: it claims that send's pending key.
        def echo_of_ours?
          return false unless SENT_ROLES.include?(@role)

          Inclamo::TiktokShopMessageKey.claim_echo!(shop_id: shop_id, tiktok_conversation_id: @conversation_id, fingerprint: @content.fingerprint,
                                                    message_id: @id, since: ECHO_WINDOW.ago)
        end

        # A send of ours in this conversation that TikTok has not answered yet.
        def send_in_flight?
          return false unless SENT_ROLES.include?(@role)

          Inclamo::TiktokShopMessageKey.for_shop(shop_id).pending
                                       .where(tiktok_conversation_id: @conversation_id, created_at: IN_FLIGHT.ago..).exists?
        end

        # Every message of one TikTok conversation is taken one at a time,
        # until the transaction ends.
        def lock_conversation!
          key = Digest::SHA256.hexdigest("inclamo-tiktok-shop:#{shop_id}:#{@conversation_id}").first(15).to_i(16)
          ActiveRecord::Base.connection.select_value("SELECT pg_advisory_xact_lock(#{key})")
        end

        # A person of the shop answered in Seller Center: the conversation is
        # the team's. The row is locked while it is still Pending, as a
        # person's reply in the dashboard takes it (Custom::Concerns::Message);
        # the hand-over event goes out after commit.
        def hand_over(conversation)
          locked = Conversation.pending.lock.find_by(id: conversation.id)
          return conversation unless locked

          locked.bot_handoff!(dispatch_event: false)
          @handed_over = locked
        end

        def create_message(conversation)
          message = conversation.messages.new(
            account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: message_type,
            content: text, source_id: @id, content_attributes: content_attributes,
            created_at: created_at, updated_at: created_at
          )
          if message.incoming?
            message.sender = conversation.contact
          elsif message.outgoing?
            message.status = :delivered
          end
          # The text is what TikTok shows the buyer; Chatwoot's Liquid
          # placeholders in an outgoing message are not filled in.
          message.define_singleton_method(:liquid_content_processed?) { true }
          attach_image(message)
          message.save!
          message
        end

        def message_type
          return :incoming if @role == ROLE_BUYER

          OUTGOING_ROLES.include?(@role) ? :outgoing : :activity
        end

        def text
          return @content.image_unavailable(locale) if @content.image_url && @download.nil?

          @content.text(locale) || (message_type == :activity ? @content.image_unavailable(locale) : nil)
        end

        def content_attributes
          attributes = {}
          card = @content.card
          attributes.merge!(Mapping.card_attributes(*card)) if card
          # Chatwoot's mark of a reply made outside the helpdesk by a person.
          attributes['external_echo'] = true if @role == ROLE_CUSTOMER_SERVICE
          attributes
        end

        # TikTok's time of the message, never later than now.
        def created_at
          seconds = @message['create_time'].to_i
          now = Time.current
          seconds.positive? ? [Time.zone.at(seconds), now].min : now
        end

        def locale
          @locale ||= Mapping.locale(@connection.account)
        end

        def client
          @client ||= Client.for_connection(@connection)
        end

        def attach_image(message)
          return unless @download && message_type != :activity

          message.attachments.new(account_id: message.account_id, file_type: :image,
                                  file: { io: @download[:file], filename: "tiktok-image-#{@id}#{IMAGE_EXTENSIONS[@download[:content_type]]}",
                                          content_type: @download[:content_type] })
        end

        # The picture, copied through Chatwoot's guarded fetch (no private
        # addresses, images only, Chatwoot's size limit) into a file that
        # outlives the fetch, since the attachment is stored after commit.
        # A picture that cannot be copied leaves a line in its place.
        def download(url)
          SafeFetch.fetch(url, allowed_content_type_prefixes: ['image/']) do |result|
            file = Tempfile.new('inclamo-tiktok-image', binmode: true)
            IO.copy_stream(result.tempfile, file)
            file.rewind
            { file: file, content_type: result.content_type }
          end
        rescue SafeFetch::Error => e
          Rails.logger.warn("[inclamo tiktok shop] image of message #{@id} of shop #{shop_id} not copied: #{e.class.name}")
          nil
        end
      end
    end
  end
end
