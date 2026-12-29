# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Monomarket
        # A request of monomarket's support ("звернення"), as the list and the
        # call for one request give it.
        class Ticket
          include Values

          CLOSED = 'CLOSED'
          # The support is one contact of a shop, whoever of its people writes.
          SUPPORT = Buyer.new(key: 'counterpart', name: nil, phone: nil, attributes: {})

          # The number of the message a request was read to with this marker, or nil.
          def self.last_read(marker)
            marker.to_s.delete_prefix('closed:').presence
          end

          def initialize(row)
            @row = row
          end

          def id
            Monomarket.said(@row['id'])
          end

          def closed?
            @row['status'] == CLOSED
          end

          # The latest message in short, without its author's name and files, or
          # nil. One without a number tells nothing: it could not be told from the
          # one before it, nor be found among the messages.
          def last_message
            last = @row['lastMessage']
            @last_message ||= Entry.new(last, brief: true) if last.is_a?(Hash) && Monomarket.said(last['id'])
          end

          def created_at
            Monomarket.time_of(@row['createdAt'])
          end

          # When something was last written, or nil where monomarket does not tell:
          # that the request itself is old says nothing of a last message without a
          # time.
          def touched_at
            last_message ? last_message.sent_at : created_at
          end

          # Changes with the last message, and when the request is closed or
          # opened again. The last message is not promised: a request without one
          # looks changed whenever its `turn` does, so that its messages are read.
          def marker(turn)
            return closing(last_message&.id) if closed?

            last_message&.id || "?#{turn}"
          end

          # The name of a closing: one for each, because a request that is opened
          # again is so with a new message.
          def closing(last_id)
            "closed:#{last_id}"
          end

          # Where a request has no time of a last message, whoever reads its
          # messages finds out how old they are. Only the `first` reading of a shop
          # has to tell its past by the request alone.
          def summary(first:, turn:)
            ThreadSummary.new(site: nil, kind: 'support', external_id: id, marker: marker(turn),
                              last_message_at: last_message&.sent_at || (as_of_the_past if first),
                              buyer: SUPPORT, subject: subject, account_id: nil, messages: nil)
          end

          # The line that a closed request ends with, after the message `last_id`,
          # whether or not that one is read this time: another name would be another
          # line. Its time is that of our learning it, monomarket does not tell when
          # it was; in whole seconds, as theirs are, so that it stands before what is
          # written after it, and not before `last_at`, the last message read.
          def closing_line(last_id, last_at)
            RemoteMessage.new(external_id: closing(last_message&.id || last_id), author: :system, text: nil,
                              label: 'inclamo.marketplaces.platforms.monomarket.closed', files: [],
                              written_at: [Time.current.floor, last_at].compact.max, edited_at: nil, delivery: nil,
                              reason: nil, subject: nil)
          end

          private

          # An open request without any time is shown as one of now, rather than
          # passed over as the shop's past.
          def as_of_the_past
            created_at || (Time.current unless closed?)
          end

          # The order or the product the request is about, under the request's own
          # title. The shop's number of an order is used only where monomarket's
          # is missing.
          def subject
            about = @row['context'].is_a?(Hash) ? @row['context'] : {}
            order = Monomarket.said(about['orderNumber']) || Monomarket.said(about['merchantOrderNumber'])
            product = Monomarket.said(about['productId'])
            type, number = order ? ['order', order] : (product && ['product', product]) || ['ticket', id]
            Subject.new(type: type, id: number, title: Monomarket.said(@row['title']), url: nil)
          end
        end
      end
    end
  end
end
