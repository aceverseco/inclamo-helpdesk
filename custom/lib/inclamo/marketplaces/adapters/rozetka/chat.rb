# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Rozetka
        # One chat of a search, read into our form. An answer holds more than is
        # taken here, such as the buyer's e-mail and beside each message of the
        # shop its manager's login, phones and e-mail: none of it is read.
        class Chat
          include Values

          # `type` of a chat; the third, 2, is a question to the shop about nothing in particular.
          ORDER = 0
          PRODUCT = 1
          MAX_NAME = 255
          # How far back a list brings the messages of a chat. As much of its past
          # is shown when a dialog begins here; anything older would look new in
          # one that has begun.
          PAST = Poll::PAST

          # The number of the chat, and the time of its last message as Rozetka
          # writes it; either may be nil.
          attr_reader :id, :updated
          # The shop's name, only where it was asked for.
          attr_reader :shop_name

          def initialize(row)
            @id = Raw.number(row['id'])
            @updated = Clock.text(row['updated'])
            @shop_name = said(row['market_title'])
            @subject = subject_of(row)
            @buyer = buyer_of(row)
            @told = Raw.rows(row['messages'])&.then { |rows| told_in(rows) }
          end

          # Its messages come along: those of a month, and all since the list was
          # last read, at `since` on Rozetka's clock. Where they do not come, or
          # nothing tells when one of them was written, the chat has to be read
          # by itself.
          def summary(since)
            told = @told if whole?
            ThreadSummary.new(site: '', kind: 'chat', external_id: id, marker: marker, last_message_at: told&.last&.written_at || changed_at,
                              buyer: @buyer, subject: @subject, account_id: nil, messages: told && recent(told, Clock.time(since)))
          end

          def reading(since)
            raise Error::InvalidResponse, 'rozetka gave a chat without its messages, or without their times' unless whole?

            own = @told.select { |entry| !entry.timed? || entry.written_at >= since.floor }
            Reading.new(messages: own.map(&:remote), closed: false, buyer: @buyer)
          end

          # Without what was said and by whom.
          def inspect
            "#<#{self.class.name} id=#{id.inspect}>"
          end

          private

          # Oldest first. Of two in one second the one with the smaller number is
          # the earlier, and without numbers they stay as they came.
          def told_in(rows)
            entries = rows.map { |row| Entry.new(row, id, changed_at) }
            told_apart(entries.each_with_index.sort_by { |entry, index| [entry.written_at.to_r, entry.number.to_i, index] }.map(&:first))
          end

          # Several that are the same in everything are known by their count. A
          # number that two different ones have is the earlier one's, and one
          # message that is shown twice is one.
          def told_apart(entries)
            equal = Hash.new(0)
            owners = {}
            entries.each do |entry|
              entry.nth = (equal[entry.traits] += 1)
              entry.number = nil if entry.number && (owners[entry.number] ||= entry.traits) != entry.traits
            end
            entries.uniq(&:id)
          end

          def whole?
            !@told.nil? && @told.all?(&:written_at)
          end

          def recent(told, since)
            from = [told.last&.written_at&.-(PAST), since].compact.min
            told.select { |entry| entry.written_at >= from }.map(&:remote)
          end

          def changed_at
            @changed_at ||= Clock.time(updated)
          end

          # Which messages there are. The time of the last one would not do: two
          # may be of one second.
          def marker
            @told ? Digest::SHA256.hexdigest(@told.map(&:id).sort.join("\n")).first(32) : "?#{updated}"
          end

          def subject_of(row)
            case Raw.count(row['type']).to_i
            when ORDER then about('order', row['order_id'])
            when PRODUCT then about('product', row['item_id'], row['item'])
            end
          end

          # Rozetka names no address of an order.
          def about(type, value, item = nil)
            number = Raw.number(value) || return
            item = {} unless item.is_a?(Hash)
            url = Raw.text(item['url'])
            Subject.new(type: type, id: number, title: said(item['name_ua']) || said(item['name']), url: (url if url&.match?(%r{\Ahttps?://\S+\z}i)))
          end

          def buyer_of(row)
            user = row['user'].is_a?(Hash) ? row['user'] : {}
            key = Raw.number(row['user_id']) || Raw.number(user['id'])
            Buyer.new(key: key, name: said(user['contact_fio']), phone: nil, attributes: {}) if key
          end

          def said(value)
            Raw.text(value)&.squish&.first(MAX_NAME).presence
          end
        end
      end
    end
  end
end
