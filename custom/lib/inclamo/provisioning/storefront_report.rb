# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The operator's run of the daily reading (StorefrontReading), at once and
    # one store after the other, with a line about each and a total: for one
    # store, or for every active store with a storefront inbox. Safe to repeat.
    class StorefrontReport
      # How the total names each outcome.
      TOTALS = { 'changed' => 'changed', 'right' => 'already right', 'kept' => 'left to the team', 'unread' => 'not read' }.freeze

      attr_reader :rows

      def initialize(shop_domain = nil)
        @rows = shop_domain.present? ? one(shop_domain) : ProvisionedAccount.with_storefront_chat.order(:id).to_a
        @counts = Hash.new(0)
      end

      # A store that fails in a way nobody foresaw is told of and does not stop
      # the others.
      def each_line
        rows.each do |row|
          account_id = row.account_id
          result = read(row)
          @counts[result.outcome] += 1
          yield "#{row.shop_domain}, account #{account_id}: #{words(result)}"
        end
      end

      def total
        "#{rows.size} #{'store'.pluralize(rows.size)}: #{TOTALS.map { |outcome, words| "#{@counts[outcome]} #{words}" }.join(', ')}"
      end

      private

      def one(shop_domain)
        row = Provisioning.store_domain(shop_domain) && ProvisionedAccount.for_store(shop_domain)
        row&.account ? [row] : []
      end

      # An inbox deleted while its store was read counts as a store without one.
      def read(row)
        result = StorefrontReading.new(row).call
        result.outcome == 'no_inbox' ? StorefrontAddress::Result.new(outcome: 'unread', reason: 'no_storefront_chat') : result
      rescue StandardError => e
        StorefrontAddress::Result.new(outcome: 'unread', reason: e.class.name)
      end

      def words(result)
        case result.outcome
        when 'changed' then "changed from #{result.carried} to #{result.named}"
        when 'right' then "already right, #{result.named}"
        when 'kept' then "left as the team set it, #{one_line(result.carried)}; the store's own address is #{result.named}"
        else "not read, #{result.reason}"
        end
      end

      # The team's text is printed to the operator's terminal: without line
      # breaks and control characters, so it cannot pass for another line.
      def one_line(text)
        text.gsub(/[\p{C}\p{Z}]+/, ' ')
      end
    end
  end
end
