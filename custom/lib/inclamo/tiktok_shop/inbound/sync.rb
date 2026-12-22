# frozen_string_literal: true

module Inclamo
  module TiktokShop
    module Inbound
      # Reads back from TikTok Shop the messages of a shop the helpdesk has
      # not seen, as TikTok advises against relying on webhooks alone, and
      # passes each through Receive, the webhook's own path: a message seen
      # before is not taken again, so reading the same messages twice changes
      # nothing.
      #
      # #recent is the reconcile job's run for a shop: the first page of the
      # shop's conversations (Get Conversations), and for each one whose
      # latest message is recent and unknown, its newest messages (Get
      # Conversation Messages, newest first) page by page until a message the
      # helpdesk knows, or an older one. #conversation does the second part for
      # one conversation (the New conversation webhook).
      #
      # The Customer Service API allows 10,000 calls a day. A run makes at most
      # CALLS of them, so a shop costs at most 1,584 a day at one run every ten
      # minutes, and 144 (the list alone) while the webhook misses nothing.
      # Messages older than WINDOW are not read back: TikTok retries a webhook
      # for about half a day.
      class Sync
        CONVERSATIONS_PAGE = 20
        MESSAGES_PAGE = 10
        WINDOW = 24.hours
        CALLS = 11
        # Receive's answers for a message that is still to be taken.
        NOT_TAKEN = %i[in_flight stopped].freeze

        # How many messages came to each of Receive's answers.
        attr_reader :results

        def initialize(connection, client: nil, calls: CALLS, now: Time.current)
          @connection = connection
          @client = client
          @calls_left = calls
          @since = (now - WINDOW).to_i
          @results = Hash.new(0)
        end

        # A run of the reconcile job for the shop. A conversation that fails
        # is left for the next run; a quota, a throttle or a refused token
        # stops the run and is raised.
        def recent
          Array(spend { client.conversations(page_size: CONVERSATIONS_PAGE) }.to_h['conversations']).each do |thread|
            break if spent?
            next unless missed?(thread)

            begin
              conversation(thread['id'].to_s, buyer: Inbound.buyer_of(thread['participants']))
            rescue Error::Throttled, Error::Unauthorized
              raise
            rescue Error, ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked => e
              Rails.logger.warn("[inclamo tiktok shop] conversation #{thread['id']} of shop #{@connection.shop_id} not read back: #{e.class.name}")
            end
          end
          results
        end

        # The newest messages of one conversation the helpdesk has not seen,
        # taken oldest first. One that cannot be taken now (a send of ours in
        # flight, a shop that stopped) stops the rest: the newer ones stay
        # unknown, so the next run reads back to it again.
        def conversation(tiktok_conversation_id, buyer: nil)
          unseen(tiktok_conversation_id).each do |message|
            result = Receive.new(@connection, message, tiktok_conversation_id: tiktok_conversation_id, buyer: buyer, client: client).call
            @results[result] += 1
            break if NOT_TAKEN.include?(result)
          end
          :synced
        end

        private

        def missed?(thread)
          return false unless thread.is_a?(Hash) && Mapping.valid_id?(thread['id'])

          latest = thread['latest_message']
          latest.is_a?(Hash) && recent?(latest) && !known?(latest)
        end

        def unseen(tiktok_conversation_id)
          messages = []
          token = nil
          until spent?
            data = spend do
              client.conversation_messages(tiktok_conversation_id, page_size: MESSAGES_PAGE, page_token: token,
                                                                   sort_order: 'DESC', sort_field: 'create_time')
            end.to_h
            page = Array(data['messages']).grep(Hash)
            fresh = page.take_while { |message| recent?(message) && !known?(message) }
            messages.concat(fresh)
            token = data['next_page_token'].presence
            break if page.empty? || fresh.size < page.size || token.nil?
          end
          messages.sort_by { |message| [message['create_time'].to_i, message['index'].to_s.to_i] }
        end

        def recent?(message)
          message['create_time'].to_i >= @since
        end

        def known?(message)
          Inclamo::TiktokShopMessageKey.known?(shop_id: @connection.shop_id, message_id: message['id'].to_s)
        end

        def spend
          @calls_left -= 1
          yield
        end

        def spent?
          @calls_left <= 0
        end

        def client
          @client ||= Client.for_connection(@connection)
        end
      end
    end
  end
end
