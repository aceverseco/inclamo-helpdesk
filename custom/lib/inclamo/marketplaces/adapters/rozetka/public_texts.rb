# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # What everybody reads of a shop on Rozetka (capability
        # rozetka-questions-and-reviews): questions about its products and
        # reviews of them are one list (ItemComment), reviews of the shop another
        # (MarketReview). As with the chats, an entry is only ever searched for:
        # nothing says whether opening one marks it as read in the cabinet.
        module PublicTexts
          include Values

          FEEDS = { 'questions' => ItemComment, 'reviews' => MarketReview }.freeze
          EVERY = 15.minutes.to_i
          PAGE = 20
          # Reading and answering need a role that works with products and reviews.
          RIGHT = :questions_and_reviews
          # Seconds: somebody waits for an answer to leave, which takes up to three
          # calls, and the web server ends a request after fifteen.
          LOOK_LIMIT = 4
          SEND_LIMIT = 5

          def self.feeds
            FEEDS.keys.map { |key| Feed.new(key: key, seconds: EVERY, public: true, right: RIGHT) }
          end

          def public_page(feed, number:, since:)
            list = FEEDS.fetch(feed.key) { raise Error::NotFound, 'rozetka has no such list' }
            rows, pages = public_rows(list, page: number, **list.since(since))
            recent, older = rows.filter_map { |row| list.new(row).entry }.partition { |entry| !entry.written_at&.<(since) }
            ended = pages ? number >= pages : rows.size < PAGE
            PublicPage.new(entries: recent, last: ended || rows.empty? || older.any?)
          end

          def public_entry(external_id)
            list, id = named(external_id)
            row = public_row(list, id)
            list.new(row).entry if row
          end

          def answer(entry, text)
            list, id = named(entry.external_id)
            list == ItemComment ? answer_comment(id, entry.subject_id, text) : answer_review(id, text)
          end

          private

          def named(external_id)
            prefix, id = external_id.to_s.split(':')
            list = FEEDS.values.find { |one| prefix == one::PREFIX }
            list && Raw.number(id) ? [list, id] : raise(Error::NotFound, 'rozetka has no such text')
          end

          # Taken is not published: Rozetka looks at an answer first.
          def answer_comment(id, item_id, text)
            product = Integer(item_id.to_s, 10, exception: false)
            said = public_post('/item-comments/create-comment', parent_id: number(id), text: text, item_id: product, is_reade: 1)
            comment = said['comment'].is_a?(Hash) ? said['comment'] : {}
            taken(Raw.number(comment['id']), ItemComment.verdict(comment['status']))
          end

          # The call needs the number of the buyer's order. It is asked for here and
          # goes nowhere else.
          def answer_review(id, text)
            row = before_sending { public_row(MarketReview, id) } || raise(Error::NotFound, 'rozetka has no such review')
            order = Raw.number(row['order_id']) || raise(Error::Refused, 'rozetka did not say which order the review is of')
            said = public_post('/market-review-replies/reply', market_review_id: number(id), order_id: number(order), comment: text)
            taken(Raw.number(said['id'])&.then { |number| MarketReview.reply_id(number) }, MarketReview.verdict(said['status']))
          end

          # Without its number nobody knows which answer in the list is ours.
          def taken(external_id, state)
            raise Error::InvalidResponse, 'rozetka did not say which answer it took' unless external_id

            Delivery.new(external_id: external_id, state: { published: :accepted, blocked: :blocked }.fetch(state, :waiting), reason: nil)
          end

          def public_post(path, body)
            data(:post, path, headers: { 'content-type' => 'application/json' }, right: RIGHT, time_limit: SEND_LIMIT, body: body.to_json)
          end

          # The entry of that number, or nil: whatever else Rozetka answers is
          # another one.
          def public_row(list, id)
            public_rows(list, **list.one(id)).first.find { |row| Raw.number(row['id']) == id }
          rescue Error::NotFound
            nil
          end

          # [the rows, how many pages there are, or nil]
          def public_rows(list, **filters)
            content = data(:get, list::PATH, headers: { 'accept-validate-exception' => '1' }, right: RIGHT, query: { **list::ASKED, **filters },
                                             time_limit: purpose == :reply ? LOOK_LIMIT : Http::TIME_LIMIT)
            rows = Raw.rows(content[list::ROWS]) || raise(Error::InvalidResponse, 'rozetka answered without a list')
            [rows, (Raw.count(content['_meta']['pageCount']) if content['_meta'].is_a?(Hash))]
          end

          # Whatever became of a look before it, the answer has not left.
          def before_sending
            yield
          rescue Error => e
            raise unless e.outcome_unknown?

            raise Error::Unreachable.new(e.message, http_status: e.http_status), cause: nil
          end
        end
      end
    end
  end
end
