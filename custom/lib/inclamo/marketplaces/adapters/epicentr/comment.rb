# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Epicentr
        # One comment on an order, read into our form. Epicentr gives a comment
        # no number, so it is known by its author, its second, its text and, among
        # those equal in all three, by its place: two equal ones are two. That
        # place is counted over the whole order, or it would depend on how many
        # were asked for.
        #
        # Nor does Epicentr say whose side the author is on. He is taken for the
        # operator, whom the shop talks to there, and whoever files the comment
        # knows the shop's own people (Adapter.author_roles?).
        class Comment
          include Values

          # RemoteMessages of the comments of an order since a time, that second
          # included, the oldest first; `rows` are all of them. One whose own time
          # cannot be read is always among them: nothing tells whether it is new,
          # and its name tells whether it is filed.
          def self.messages(rows, since: nil)
            places = Hash.new(0)
            named = in_order(rows.grep(Hash)).map { |comment| [comment, places[comment.known_by] += 1] }
            named.filter_map { |comment, place| comment.message(place) if since.nil? || comment.since?(since.floor) }
          end

          # Epicentr names no order. In an answer that begins with the latest, the
          # comments of one second stand the other way round too.
          def self.in_order(rows)
            comments = dated(rows)
            first, *, last = comments.map(&:written_at)
            comments.reverse! if last && first > last
            comments.each_with_index.sort_by { |comment, index| [comment.written_at, index] }.map(&:first)
          end

          # A comment whose own time cannot be read has that of the one before it.
          def self.dated(rows)
            earlier = rows.filter_map { |row| time_of(row['createdAt']) }.first || Time.current
            rows.map { |row| new(row, earlier).tap { |comment| earlier = comment.written_at } }
          end
          private_class_method :in_order, :dated

          # Epicentr's times are in UTC. One before 1970 stands for none, such as
          # the year 0 some systems write for an empty date.
          def self.time_of(value)
            time = ActiveSupport::TimeZone['UTC'].iso8601(value) if value.is_a?(String)
            time if time&.to_i&.positive?
          rescue ArgumentError
            nil
          end

          attr_reader :written_at

          # `earlier` is for a comment whose own time cannot be read.
          def initialize(row, earlier = nil)
            @row = row
            @sent_at = self.class.time_of(row['createdAt'])
            @written_at = @sent_at || earlier
          end

          # The second and not its spelling: the answer to a comment that was sent
          # need not write it as the list does.
          def known_by
            [author_id, @sent_at ? @sent_at.to_i : @row['createdAt'], @row['content']]
          end

          # A digest, because the text is not to be kept with the message's key.
          def id(place = 1)
            Digest::SHA256.hexdigest([*known_by, place].to_json)
          end

          def since?(time)
            @sent_at.nil? || @sent_at >= time
          end

          # Whether it has all that it is known by.
          def whole?
            author_id.present? && @sent_at.present? && @row['content'].is_a?(String)
          end

          def message(place)
            RemoteMessage.new(external_id: id(place), author: unreadable? ? :system : :platform, author_id: author_id, author_name: author_name,
                              text: (text unless unreadable?), label: nil, files: [], written_at: written_at, edited_at: nil, delivery: nil,
                              reason: nil, subject: nil, unreadable: unreadable?)
          end

          def author_id
            Epicentr.word(@row['userId'])
          end

          def author_name
            Epicentr.word(@row.values_at('firstName', 'lastName').grep(String).join(' '))
          end

          # Never what somebody wrote, or who.
          def inspect
            "#<#{self.class.name} written_at=#{written_at.inspect}>"
          end
          alias to_s inspect

          private

          # In another form than Epicentr's: there is no saying what was written, or
          # where it belongs.
          def unreadable?
            @sent_at.nil? || !@row['content'].is_a?(String)
          end

          # As it was written, with its line breaks. The database takes no NUL.
          def text
            @row['content'].delete("\u0000").presence if @row['content'].is_a?(String)
          end
        end
      end
    end
  end
end
