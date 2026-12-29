# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # A question about a product or a review of it, with what was written under
        # it. Beside what is taken here an answer of Rozetka has the author's email,
        # his number and the number of his order: none of it is read.
        class ItemComment
          include Values
          include Words

          PATH = '/item-comments/search'
          ROWS = 'itemComments'
          PREFIX = 'item-comment'
          ASKED = { sort: '-created', expand: 'children,attachments' }.freeze
          PUBLISHED = %w[active auto_activated].freeze
          # The variants of a block go on after this word.
          LOCKED = 'locked'

          # What narrows a search to those written since a time, and to one.
          def self.since(time)
            { createdFrom: Clock.shown(time)[0, 10] }
          end

          def self.one(id)
            { commentId: id }
          end

          # :published, :blocked, or :in_review where Rozetka has not decided. One
          # that it lists without a word is shown.
          def self.verdict(status)
            return :published if status.blank? || PUBLISHED.include?(status)

            status.to_s.start_with?(LOCKED) ? :blocked : :in_review
          end

          def initialize(row)
            @row = row
          end

          # Nil for one that belongs under another, and comes along with it.
          def entry
            id = Raw.number(@row['id'])
            return if id.nil? || Raw.number(@row['parent_id'])

            PublicEntry.new(external_id: "#{PREFIX}:#{id}", kind: @row['type'] == 'question' ? 'question' : 'review', subject: subject,
                            texts: [text(@row, 'buyer', details), *children])
          end

          private

          def subject
            item = @row['item'].is_a?(Hash) ? @row['item'] : {}
            record = @row['record'].is_a?(Hash) ? @row['record'] : {}
            number = [item['id'], record['id'], @row['record_id']].filter_map { |id| Raw.number(id) }.first
            title = line(item['name_ua']) || line(item['name']) || line(record['title'])
            Subject.new(type: 'product', id: number, title: title, url: address(item['url']))
          end

          def children
            rows = Raw.rows(@row['children']).to_a.select { |row| Raw.number(row['id']) }
            texts = rows.map { |row| text(row, Raw.count(row['is_market']) == 1 ? 'shop' : 'buyer') }
            texts.sort_by { |one| [one.written_at.to_r, one.external_id.to_i] }
          end

          def text(row, author, details = {})
            PublicText.new(external_id: Raw.number(row['id']), author: author, author_name: (line(row['name']) if author == 'buyer'),
                           text: words(row['text'], html: row['allow_html']), details: details, state: self.class.verdict(row['status']), reason: nil,
                           written_at: Clock.time(row['created']))
          end

          def details
            mark = Raw.count(@row['mark'])
            pictures = Raw.rows(@row['attachments']).to_a.count { |file| file['type'].nil? || file['type'] == 'images' }
            { 'mark' => (mark if mark&.between?(1, 5)), 'advantages' => words(@row['dignity']), 'shortcomings' => words(@row['shortcomings']),
              'pictures' => (pictures if pictures.positive?) }.compact
          end
        end
      end
    end
  end
end
