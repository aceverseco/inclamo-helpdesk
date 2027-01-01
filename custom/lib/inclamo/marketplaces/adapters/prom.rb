# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # Prom.ua (https://public-api.docs.prom.ua). The seller makes the key in
      # the cabinet and sets its rights and its end there; no call names the
      # shop, the rights or the end. The shop's number is only inside the names
      # of its dialogs.
      class Prom < Adapter
        BASE_URL = 'https://my.prom.ua/api/v1'
        # The site among those one key opens (`project` of the API).
        PROJECT = 'promua'
        # The most dialogs one answer holds.
        ROOMS = 20
        # {user}_{company}_buyer: who writes, and to which shop.
        ROOM = /\A(\d+)_(\d+)_buyer\z/
        # The group of rights the chat calls need.
        CHAT = :chat
        # Two users: one dialog may be a chat with another seller, and its
        # name holds that seller's number.
        CERTAIN_FROM = 2

        def self.key
          'prom'
        end

        def self.title(_site = nil)
          'Prom.ua'
        end

        def self.counterpart
          :buyer
        end

        def self.credential_fields
          [Field.new(name: 'token', secret: true, required: true, kind: :text),
           Field.new(name: 'credential_expires_on', secret: false, required: false, kind: :date)]
        end

        def self.feeds(_connection)
          [Feed.new(key: 'prom', seconds: 30)]
        end

        # The number under which at least two users have dialogs, and more of
        # them than under any other.
        def self.own_account(thread_ids)
          names = thread_ids.filter_map { |id| ROOM.match(id.to_s)&.captures }.uniq
          users = names.map(&:last).tally
          number, most = users.max_by(&:last)
          number if most.to_i >= CERTAIN_FROM && users.values.count(most) == 1
        end

        # The API's documents forbid neither links nor contacts.
        def self.rules
          Rules.new(text_limit: 2000, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                    file_types: %w[image/jpeg image/png application/pdf], file_size: 10.megabytes, files_per_reply: nil,
                    automatic_texts: Rules::AUTOMATIC_TEXTS)
        end

        # Prom names no limit; this one is ours.
        def self.requests_per_minute
          600
        end

        # The newest dialogs show that the key reads chats, and may tell whose
        # it is. Whether it may write cannot be seen without writing.
        def check
          rooms = data(:get, '/chat/rooms', query: { project: PROJECT, sort: 'desc', limit: ROOMS }, right: CHAT)['rooms']
          raise Error::InvalidResponse, 'prom answered without dialogs' unless rooms.is_a?(Array)

          names = rooms.filter_map { |room| room['ident'] if room.is_a?(Hash) }
          Identity.new(external_account_id: self.class.own_account(names), name: nil, expires_at: nil)
        end

        private

        # What an answer holds. A failure may also come with the status 200,
        # and then only its body tells.
        def data(method, path, **)
          payload = request(method, path, headers: headers, **).json
          raise Error::InvalidResponse, 'prom answered in another form' unless payload.is_a?(Hash)
          raise Error::Refused.new('prom refused the request', reason: words(payload['message'])) if payload['status'] == 'error'

          payload['data'].is_a?(Hash) ? payload['data'] : {}
        end

        def words(message)
          message.to_s.squish.first(200).presence
        end

        # A key with a letter no header can carry is not one of Prom's.
        def headers
          token = credential('token').to_s
          raise Error::Unauthorized, 'this is not a key of prom' unless token.match?(/\A[\x21-\x7E]+\z/)

          { 'authorization' => "Bearer #{token}", 'accept' => 'application/json' }
        end
      end
    end
  end
end
