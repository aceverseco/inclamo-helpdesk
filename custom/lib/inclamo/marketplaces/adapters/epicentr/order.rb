# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      class Epicentr
        # One order of the list, read into our form. It comes with the name,
        # phone, email and address of its buyer and of who receives it: only the
        # fields named here are read of it, so none of these goes further.
        class Order
          include Values

          # A uuid, by the documents. It is kept as the dialog's name.
          ID = /\A[\w-]{1,255}\z/

          # The orders among the rows of an answer, each once. What is no order
          # costs only itself, but an answer without any is none.
          def self.of(rows)
            orders = rows.grep(Hash).map { |row| new(row) }.select(&:whole?).uniq(&:id)
            return orders if orders.any? || rows.empty?

            raise Error::InvalidResponse, 'epicentr answered with orders of another form'
          end

          def initialize(row)
            @row = row
          end

          def id
            @row['id']
          end

          def whole?
            id.is_a?(String) && id.match?(ID) && count.present?
          end

          # Nobody commented on most orders of a shop: those are no dialogs. The
          # buyer's own note on an order is another field and no comment.
          def commented?
            count.positive?
          end

          def company
            Epicentr.word(@row['companyId'])
          end

          def summary(last_message_at)
            ThreadSummary.new(site: '', kind: 'order_comments', external_id: id, marker: count.to_s, last_message_at: last_message_at, buyer: nil,
                              subject: Subject.new(type: 'order', id: Epicentr.word(@row['number']) || id, title: nil, url: nil),
                              account_id: company, messages: nil)
          end

          # Never whose order it is.
          def inspect
            "#<#{self.class.name} id=#{id.inspect}>"
          end
          alias to_s inspect

          private

          def count
            Integer(@row['commentsCount'], exception: false)
          end
        end
      end
    end
  end
end
