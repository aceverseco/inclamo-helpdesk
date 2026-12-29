# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # A buyer's review of the shop, with the one text that stands under it: as a
        # rule the shop's answer. Beside what is taken here an answer of Rozetka has
        # the buyer's order with his phone: none of it is read.
        class MarketReview
          include Values
          include Words

          PATH = '/market-reviews/search'
          ROWS = 'marketReviews'
          PREFIX = 'market-review'
          ASKED = { sort: '-created_at', pageSize: 20 }.freeze
          PUBLISHED = 'active'
          # Of the answer: 1 new, 2 in moderation, 3 blocked, 4 published, 5 blocked
          # for bad language.
          REPLY_PUBLISHED = 4
          REPLY_BLOCKED = [3, 5].freeze
          # Who wrote it: 1 the shop, 2 the buyer.
          BY_BUYER = 2
          # Of the price and stock being as shown, the service, the delivery and the payment.
          VOTED_ON = %w[convenience manager delivery payment].freeze
          # What the buyer said of the review as a whole, and of three of these.
          SAID = %w[comment review_convenience review_manager review_delivery].freeze
          VOTES = %w[excellent good middle bad worst].freeze
          OPINIONS = %w[like middle dislike].freeze

          # The search has no filter by date.
          def self.since(_time)
            {}
          end

          def self.one(id)
            { id: id }
          end

          # Reviews and answers are numbered apart.
          def self.reply_id(number)
            "reply:#{number}"
          end

          def self.verdict(reply_status)
            case Raw.count(reply_status)
            when REPLY_PUBLISHED then :published
            when *REPLY_BLOCKED then :blocked
            else :in_review
            end
          end

          def initialize(row)
            @row = row
          end

          # About no product: the shop itself is what it is about.
          def entry
            id = Raw.number(@row['id']) || return
            PublicEntry.new(external_id: "#{PREFIX}:#{id}", kind: 'review', subject: nil, texts: [review(id), reply].compact)
          end

          private

          def review(id)
            said = SAID.filter_map { |field| words(@row[field]) }.uniq
            PublicText.new(external_id: "review:#{id}", author: 'buyer', author_name: buyer, text: said.join("\n\n").presence, details: votes,
                           state: verdict, reason: nil, written_at: Clock.time(@row['created_at']))
          end

          def buyer
            line(@row['user'])
          end

          def verdict
            return :published if @row['status'] == PUBLISHED

            @row['status'].to_s.start_with?(ItemComment::LOCKED) ? :blocked : :in_review
          end

          def votes
            given = VOTED_ON.index_with { |what| @row["vote_#{what}"] }.select { |_what, vote| VOTES.include?(vote) }
            { 'opinion' => (@row['vote'] if OPINIONS.include?(@row['vote'])), 'votes' => given.presence }.compact
          end

          # Its reason is Rozetka's own word on a block.
          def reply
            row = @row['reply'].is_a?(Hash) ? @row['reply'] : {}
            id = Raw.number(row['id']) || return
            state = self.class.verdict(row['status'])
            by = Raw.count(row['user_type']) == BY_BUYER ? { author: 'buyer', author_name: buyer } : { author: 'shop', author_name: nil }
            PublicText.new(external_id: self.class.reply_id(id), text: words(row['comment']), details: {}, state: state,
                           reason: (line(row['reason']) if state == :blocked), written_at: Clock.time(row['created_at']), **by)
          end
        end
      end
    end
  end
end
