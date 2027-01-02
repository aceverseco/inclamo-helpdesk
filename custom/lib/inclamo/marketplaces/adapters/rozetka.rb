# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # Rozetka (https://api-seller.rozetka.com.ua/apidoc): the private chats of
      # a shop with its buyers, and what everybody reads of it (PublicTexts). The
      # seller makes the key in the cabinet for one of the shop's roles; it dies
      # when nobody uses it for 24 hours. No call names the shop.
      #
      # Two things are unlike other platforms. A failure comes under the status
      # 200, so an answer counts by what it says (Failure). And a chat that is
      # opened is marked as read in the seller's cabinet, so chats are only ever
      # searched for, never opened.
      class Rozetka < Adapter
        include PublicTexts

        BASE_URL = 'https://api-seller.rozetka.com.ua'
        # The lists of chats, `msgType` of the API: about orders; about products,
        # with the questions to the shop. What a search is to bring along of each.
        # Two extras are never asked for: `order` holds the buyer's phone and
        # `market` the shop's bank account.
        LISTS = { 'orders' => 'messages', 'items' => 'messages,item' }.freeze
        # Where the seller puts a chat away: looked through only for one we know.
        BIN = 'deleted'
        # The latest changed chat first; by default they go by when they were read.
        LATEST_FIRST = '-updated'
        # Chats on a page, where an answer does not say how many pages there are.
        PAGE = 20
        # Reading and answering need one right of the role.
        MESSAGES = :messages

        # Signs Rozetka forbids in a chat, and what stands for them in a text of
        # the AI agent: a sign that is just taken away could turn a sentence round.
        SIGNS = { '<->' => ' – ', '->' => ' – ', '<-' => ' – ', '=>' => ' – ', '>=' => ' не менше ', '<=' => ' не більше ',
                  '=' => ' – ', '+' => ' плюс ', '<' => ' менше ', '>' => ' більше ' }.freeze

        # The reason of a reply with a file: a text of ours, Rozetka is not asked.
        NO_FILES = :files_not_built
        # In bytes: a longer answer to a call for a file is the file.
        LARGEST_FAILURE = 64.kilobytes
        # What a text may hold in place of its own signs and lines when it is read back.
        MARKUP = /<[^<>]*>|&#?\w+;/

        # A page of a search: how many pages and chats there are is nil where the
        # answer does not say.
        Found = Data.define(:chats, :pages, :total)

        def self.key
          'rozetka'
        end

        def self.title(_site = nil)
          'Rozetka'
        end

        def self.counterpart
          :buyer
        end

        def self.credential_fields
          [Field.new(name: 'token', secret: true, required: true, kind: :text)]
        end

        def self.feeds(_connection)
          LISTS.keys.map { |list| Feed.new(key: list, seconds: 60, right: MESSAGES) } + PublicTexts.feeds
        end

        # A review of the shop takes one answer; after that it can only be changed
        # in the cabinet.
        def self.answered_once?(entry)
          entry.about_shop?
        end

        # Rozetka makes a key for a role of the shop and lets nobody change what a
        # role may.
        def self.rights_by_role?
          true
        end

        # The buyer's alone. Each order has a chat from its first minute, and
        # after it is done Rozetka asks there for a review: if either counted,
        # every order would open a conversation.
        def self.opens_conversation?(message)
          message.author == :buyer
        end

        # The API names a chat by its number and by nothing else.
        def self.thread_ids_unique?
          true
        end

        # Rozetka forbids advertising, addresses, phones and other contacts. The
        # length is what integrators report; Rozetka names none. It does not say
        # how a file is sent.
        def self.rules
          Rules.new(text_limit: 4000, split: true, links: false, contacts: false, forbidden: SIGNS.keys, replacements: SIGNS, file_types: [],
                    no_files: NO_FILES, file_size: nil, files_per_reply: nil, automatic_texts: Rules::AUTOMATIC_TEXTS)
        end

        # Rozetka names no limit; this one is ours.
        def self.requests_per_minute
          300
        end

        # A reply is moderated after it was taken, and how long that lasts is not said.
        def self.settle_after(state)
          return super unless state == :waiting

          [15, 45, 120, 5.minutes, 15.minutes, 1.hour, 4.hours, 12.hours, 24.hours].map(&:to_i)
        end

        # A role may see one kind of chats and not the other: both are asked for.
        def check
          chats = LISTS.keys.flat_map { |list| search(list, expand: 'market_title').chats }
          Identity.new(external_account_id: nil, name: chats.filter_map(&:shop_name).first, expires_at: nil)
        end

        # A page of a list, with all the messages of its chats.
        def list(feed, cursor:)
          raise Error::NotFound, 'rozetka has no such list' unless LISTS.key?(feed.key)

          place = Place.at(cursor, connection.started_at)
          found = search(feed.key, page: place.page, updated_from: place.day)
          following = place.after(found)
          Page.new(threads: found.chats.map { |chat| chat.summary(place.since) }, cursor: following.to_s, complete: following.complete?)
        end

        # A chat is in one of the two lists, and which one the search has to be
        # told. An order's is in the first; where the others are is no more than
        # what integrators say, so both are looked through before it is missing.
        # One that was put away since it was shown is still to be finished.
        def read(thread, since:)
          lists = thread.subject_type == 'order' ? LISTS.keys : LISTS.keys.reverse
          chat = [*lists, BIN].lazy.filter_map { |list| find(list, thread.external_id) }.first
          raise Error::NotFound, 'rozetka has no such chat' unless chat

          chat.reading(since)
        end

        # A failure comes in place of the file, under the status 200 as well.
        def open_file(remote_file)
          raise Error::NotFound, 'rozetka gave no number of the file' if remote_file.ref.blank?

          file = remote_file.with(ref: "#{self.class.base_url}/messages/download-file/#{remote_file.ref}")
          download(file, headers: headers('accept' => '*/*')) do |io|
            refuse_failure(io)
            yield io
          end
        end

        # Texts alone. The rules let no file come so far; if one does, nothing of
        # its reply leaves.
        def plan(reply)
          raise without_files if reply.files.present?

          Text.split(reply.text.to_s, self.class.rules.text_limit).map { |text| Unit.new(kind: :text, text: text, files: []) }
        end

        # Taken is not sent: a moderator, or a machine, may still block it.
        def deliver(thread, unit)
          raise without_files if unit.files.present?
          raise Error::NotFound, 'the buyer of this chat is not known' unless buyer_known?(thread)

          message = data(:post, '/messages/create', headers: { 'content-type' => 'application/json' }, body: {
            chat_id: number(thread.external_id), receiver_id: number(thread.buyer_id), body: unit.text, sendEmailUser: 0
          }.to_json)
          compare_clocks(message['created'])
          verdict = Moderation.of(message['status'])
          Delivery.new(external_id: Raw.number(message['id']), state: verdict.blocked? ? :blocked : :waiting, reason: verdict.reason)
        end

        # A text is known again by its letters and digits. That it comes back
        # sign for sign is not said, and one that is not known would be sent again.
        def fingerprint(message)
          words = message.text.to_s.scrub.gsub(MARKUP, ' ').scan(/[[:alnum:]]+/).join(' ')
          words.present? ? super(message.with(text: words)) : super
        end

        # The smallest call there is, for the hours when nothing else is asked.
        def keep_alive
          data(:get, '/messages/counts')
          nil
        end

        private

        # Without `Accept-Validate-Exception` a filter Rozetka does not
        # understand is passed over, and the wrong chats come.
        def search(list, expand: LISTS.fetch(list), page: 1, **filters)
          content = data(:get, '/messages/search', headers: { 'accept-validate-exception' => '1' },
                                                   query: { msgType: list, sort: LATEST_FIRST, page: page, expand: expand, **filters })
          rows = Raw.rows(content['chats'])
          raise Error::InvalidResponse, 'rozetka answered without chats' unless rows

          meta = content['_meta'].is_a?(Hash) ? content['_meta'] : {}
          Found.new(chats: rows.map { |row| Chat.new(row) }.select(&:id), pages: Raw.count(meta['pageCount']), total: Raw.count(meta['totalCount']))
        end

        # The chat of that number, or nil: another one must not get in, whatever
        # Rozetka answers.
        def find(list, id)
          search(list, id: id, expand: LISTS.fetch(list, LISTS['items'])).chats.find { |chat| chat.id == id }
        rescue Error::NotFound
          nil
        end

        # The content of an answer that says it is a success.
        def data(method, path, headers: {}, right: MESSAGES, **)
          answer = request(method, path, headers: headers(headers), right: right, **)
          said = answer.json
          raise error_for(answer, right) unless said.is_a?(Hash) && said['success'] == true
          raise Error::InvalidResponse, 'rozetka answered without a content' unless said['content'].is_a?(Hash)

          said['content']
        end

        def error_for(answer, right)
          Failure.of(answer, right)
        end

        # A key with a letter no header can carry is not one of Rozetka's.
        # Its reasons come in Ukrainian where it has them.
        def headers(more = {})
          token = credential('token').to_s
          raise Error::Unauthorized, 'this is not a key of rozetka' unless token.match?(/\A[\x21-\x7E]+\z/)

          { 'authorization' => "Bearer #{token}", 'accept' => 'application/json', 'content-language' => 'uk' }.merge(more)
        end

        def refuse_failure(io)
          return if io.size > LARGEST_FAILURE

          failure = Failure.new(Http::Answer.new(status: 200, headers: {}, body: io.read), MESSAGES)
          io.rewind
          raise failure.error if failure.refused?
        end

        # A dialog whose buyer the platform did not name is kept under its own
        # number in place of his, and at Rozetka that is some other person's.
        def buyer_known?(thread)
          thread.buyer_id.present? && thread.buyer_id.to_s != thread.external_id.to_s
        end

        def without_files
          Error::Refused.new('files cannot be sent to rozetka', reason: NO_FILES)
        end

        def number(value)
          Integer(value.to_s, 10, exception: false) || value
        end

        # That its times are of Kyiv is a guess. Where it is wrong, a new message
        # looks old and our own is not found again, and nothing else would tell.
        def compare_clocks(created)
          time = Clock.time(created)
          return if time.nil? || (time - Time.current).abs <= Clock::DIFFERENCE

          Rails.logger.error("[inclamo] the time in rozetka's answer is #{((time - Time.current) / 60).round} minutes from ours: is it of Kyiv?")
        end
      end
    end
  end
end
