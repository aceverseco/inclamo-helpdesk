# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # The sends of one reply whose outcome TikTok never told (a timeout, an
    # answer that could not be read), settled before Retry sends anything
    # (SendService). TikTok may have delivered such a send without its echo
    # having come yet, so a pending key alone never says that it was lost.
    #
    # Each is looked for among the conversation's messages on TikTok (Get
    # Conversation Messages), newest first, back to the moment it was sent and
    # at most PAGES pages:
    #
    # - a message that says the same, in a role the helpdesk sends with, under
    #   an id the helpdesk does not know: that is the send. It is recorded and
    #   not sent again;
    # - the conversation read back that far without it, and the send no longer
    #   in flight (Inbound::Receive::IN_FLIGHT): it did not arrive. Its key goes
    #   and the part is sent again;
    # - anything else leaves the outcome unknown (Unsettled): the key stays, so
    #   a late echo still claims it, and nothing is sent.
    class EarlierSends
      # Nobody can say yet whether an earlier send arrived.
      class Unsettled < StandardError; end

      PAGES = 10
      PAGE_SIZE = 10
      # Between TikTok's clock and this one.
      CLOCK_SLACK = 2.minutes

      def initialize(connection, tiktok_conversation_id, message, client: nil)
        @connection = connection
        @conversation_id = tiktok_conversation_id
        @message = message
        @client = client
      end

      # Yields each send found on TikTok with TikTok's id of it. Raises
      # Unsettled, or TikTok's own error, when one is still unknown.
      def settle!
        pending = Inclamo::TiktokShopMessageKey.pending.where(chatwoot_message_id: @message.id).order(:id).to_a
        return if pending.empty?

        candidates, complete = sent_since(pending.first.created_at - CLOCK_SLACK)
        pending.each do |key|
          found = candidates.find { |one| says?(one, key) }
          next yield(key, candidates.delete(found)[:id]) if found
          raise Unsettled, 'an earlier send of this reply has no known outcome' unless complete && key.created_at < Inbound::Receive::IN_FLIGHT.ago

          # It did not arrive, unless its echo claimed it this very moment.
          Inclamo::TiktokShopMessageKey.pending.where(id: key.id).delete_all
        end
      end

      private

      def says?(candidate, key)
        candidate[:fingerprint] == key.fingerprint && candidate[:time] >= (key.created_at - CLOCK_SLACK).to_i
      end

      # The messages of the conversation since `time` that may be ours and
      # whose ids the helpdesk does not know, and whether all of them were read.
      def sent_since(time)
        messages, complete = read_since(time.to_i)
        candidates = messages.select { |message| ours?(message) }.map do |message|
          { id: message['id'].to_s, time: message['create_time'].to_i,
            fingerprint: Inbound::Content.new(message['type'], message['content']).fingerprint }
        end
        known = Inclamo::TiktokShopMessageKey.for_shop(@connection.shop_id).where(message_id: candidates.pluck(:id)).pluck(:message_id)
        [candidates.select { |one| one[:fingerprint] && known.exclude?(one[:id]) }, complete]
      end

      def ours?(message)
        sender = message['sender']
        sender.is_a?(Hash) && Inbound::Receive::SENT_ROLES.include?(sender['role'].to_s) && Mapping.valid_id?(message['id'])
      end

      def read_since(seconds)
        messages = []
        token = nil
        PAGES.times do
          data = client.conversation_messages(@conversation_id, page_size: PAGE_SIZE, page_token: token,
                                                                sort_order: 'DESC', sort_field: 'create_time').to_h
          page = Array(data['messages']).grep(Hash)
          messages.concat(page)
          token = data['next_page_token'].presence
          return [messages, true] if page.empty? || token.nil? || page.last['create_time'].to_i < seconds
        end
        [messages, false]
      end

      def client
        @client ||= Client.for_connection(@connection)
      end
    end
  end
end
