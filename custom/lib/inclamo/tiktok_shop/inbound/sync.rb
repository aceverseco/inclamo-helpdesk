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
      # #recent is the reconcile job's run for a shop: the shop's conversations
      # with a message within WINDOW (Get Conversations, at most LIST_PAGES
      # pages of 20), and each of them whose latest message is not the one it
      # was last read up to. #conversation reads one (also for the New
      # conversation webhook): its messages, newest first (Get Conversation
      # Messages), back to the one it was last read up to, or to the start of
      # WINDOW, and at most MESSAGE_PAGES pages of 10. Every one of them the
      # helpdesk does not know is taken, so a message the webhook missed is
      # found under the newer ones the webhook brought.
      #
      # How far a conversation was read is kept in Redis while it matters
      # (WINDOW), and only once all of its messages up to there are taken.
      # Losing it costs a few calls and loses nothing.
      #
      # The Customer Service API allows 10,000 calls a day. A run makes at most
      # CALLS of them, so a shop costs at most 4,320 a day at one run every ten
      # minutes, and 144 (one page of the list) while nobody writes. The
      # conversations a run has no calls left for are read by the next ones,
      # those with a message the helpdesk does not know first. Messages older
      # than WINDOW are not read back: TikTok retries a webhook for about half
      # a day.
      class Sync
        LIST_PAGES = 5
        CONVERSATIONS_PAGE = 20
        MESSAGE_PAGES = 5
        MESSAGES_PAGE = 10
        WINDOW = 24.hours
        CALLS = 30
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

        # A run of the reconcile job for the shop. A conversation that fails,
        # for whatever reason, is left for the next run and keeps no other
        # conversation or shop from being read; a quota, a throttle or a
        # refused token stops the run and is raised.
        def recent
          to_read.each do |thread|
            break if spent?

            begin
              conversation(thread['id'].to_s, buyer: Inbound.buyer_of(thread['participants']))
            rescue Error::Throttled, Error::Unauthorized
              raise
            rescue StandardError => e
              Rails.logger.warn("[inclamo tiktok shop] conversation #{thread['id']} of shop #{@connection.shop_id} not read back: #{e.class.name}")
            end
          end
          results
        end

        # The messages of one conversation the helpdesk has not seen, taken
        # oldest first. One that cannot be taken now (a send of ours in flight,
        # a shop that stopped) stops the rest, and the next run reads back to
        # it again.
        def conversation(tiktok_conversation_id, buyer: nil)
          messages, complete = read_back(tiktok_conversation_id)
          known = known_ids(messages)
          messages.reject { |message| known.include?(message['id'].to_s) }.each do |message|
            result = Receive.new(@connection, message, tiktok_conversation_id: tiktok_conversation_id, buyer: buyer, client: client).call
            @results[result] += 1
            return :synced if NOT_TAKEN.include?(result)
          end
          remember(tiktok_conversation_id, messages.last) if complete && messages.any?
          :synced
        end

        private

        # The active conversations not read up to their latest message yet. One
        # whose latest message is unknown has missed something for certain; the
        # others may have, under what the webhook brought.
        def to_read
          threads = active_threads.reject { |thread| read_up_to(thread['id']).last == thread['latest_message']['id'].to_s }
          known = known_ids(threads.pluck('latest_message'))
          threads.partition { |thread| known.exclude?(thread['latest_message']['id'].to_s) }.flatten(1)
        end

        # TikTok does not document the order of the list, so its pages are read
        # until one holds no active conversation.
        def active_threads
          threads = []
          token = nil
          LIST_PAGES.times do
            data = spend { client.conversations(page_size: CONVERSATIONS_PAGE, page_token: token) }.to_h
            active = Array(data['conversations']).select { |thread| active?(thread) }
            threads.concat(active)
            token = data['next_page_token'].presence
            return threads.uniq { |thread| thread['id'] } if active.empty? || token.nil?
          end
          Rails.logger.warn("[inclamo tiktok shop] shop #{@connection.shop_id} has more than #{threads.size} active conversations; " \
                            'the rest not read back')
          threads.uniq { |thread| thread['id'] }
        end

        def active?(thread)
          return false unless thread.is_a?(Hash) && Mapping.valid_id?(thread['id'])

          latest = thread['latest_message']
          latest.is_a?(Hash) && latest['create_time'].to_i >= @since
        end

        # The conversation's messages since it was last read, oldest first, and
        # whether the run's calls lasted that far back.
        def read_back(tiktok_conversation_id)
          from = [read_up_to(tiktok_conversation_id).first, @since].max
          messages = []
          token = nil
          MESSAGE_PAGES.times do
            return [oldest_first(messages), false] if spent?

            data = spend do
              client.conversation_messages(tiktok_conversation_id, page_size: MESSAGES_PAGE, page_token: token,
                                                                   sort_order: 'DESC', sort_field: 'create_time')
            end.to_h
            page = Array(data['messages']).grep(Hash)
            fresh = page.take_while { |message| message['create_time'].to_i >= from }
            messages.concat(fresh)
            token = data['next_page_token'].presence
            return [oldest_first(messages), true] if page.empty? || fresh.size < page.size || token.nil?
          end
          Rails.logger.warn("[inclamo tiktok shop] conversation #{tiktok_conversation_id} of shop #{@connection.shop_id} read back " \
                            "#{messages.size} messages only")
          [oldest_first(messages), true]
        end

        def oldest_first(messages)
          messages.sort_by { |message| [message['create_time'].to_i, message['index'].to_s.to_i] }
        end

        def known_ids(messages)
          ids = messages.map { |message| message['id'].to_s }
          Inclamo::TiktokShopMessageKey.for_shop(@connection.shop_id).where(message_id: ids).pluck(:message_id).to_set
        end

        # [TikTok's time, id] of the message the conversation was read up to.
        def read_up_to(tiktok_conversation_id)
          time, id = ::Redis::Alfred.get(read_key(tiktok_conversation_id)).to_s.split(':', 2)
          [time.to_i, id]
        end

        def remember(tiktok_conversation_id, message)
          ::Redis::Alfred.set(read_key(tiktok_conversation_id), "#{message['create_time'].to_i}:#{message['id']}", ex: WINDOW.to_i)
        end

        def read_key(tiktok_conversation_id)
          "inclamo:tiktok_shop:#{@connection.id}:read_up_to:#{tiktok_conversation_id}"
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
