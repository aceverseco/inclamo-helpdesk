# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The public questions and reviews of the shops a member may see, and which of
    # them wait for an answer (capability rozetka-questions-and-reviews). A row, the
    # filter that finds it and the number beside the filter are one condition of the
    # same query, so they never tell different things.
    class PublicEntries
      class InvalidCursor < StandardError; end

      PER_PAGE = 25
      THREADS = 'inclamo_marketplace_threads'
      # The kinds as people tell them apart: a review of no product is the shop's.
      KINDS = {
        'question' => "#{THREADS}.kind = 'question'",
        'product_review' => "(#{THREADS}.kind = 'review' AND #{THREADS}.subject_type IS NOT NULL)",
        'shop_review' => "(#{THREADS}.kind = 'review' AND #{THREADS}.subject_type IS NULL)"
      }.freeze
      # The time and the id of the last row of a page, so that one that moves up
      # meanwhile neither repeats a row further on nor hides one.
      CURSOR = /\A(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z)_(\d{1,18})\z/

      # `rows` have `waits` beside their own columns; `waiting` is how many wait of
      # those the filters let through.
      Page = Data.define(:rows, :waiting, :next)

      # The kind of an entry, as in KINDS.
      def self.kind(entry)
        return 'question' if entry.kind == 'question'

        entry.about_shop? ? 'shop_review' : 'product_review'
      end

      # `inboxes` are the member's own; an administrator has all of the account's.
      def initialize(account_id, inboxes)
        @shops = Inclamo::MarketplaceConnection.where(account_id: account_id, platform: Marketplaces.public_platforms, inbox_id: inboxes.select(:id))
      end

      # Connected now or before, the longest known first.
      def shops
        @shops.order(:id)
      end

      # Those that wait come with the longest waiting first; all of them, with the
      # latest first.
      def page(shop: nil, kind: nil, waiting: false, cursor: nil)
        found = entries
        found = found.where(connection_id: shop) if shop
        found = found.where(KINDS.fetch(kind)) if kind
        direction = waiting ? :asc : :desc
        rows = (waiting ? found.where(waits) : found).then { |all| after(cursor, all, direction) }
        rows = with_facts(rows).order(last_message_at: direction, id: direction).limit(PER_PAGE + 1).to_a
        Page.new(rows: whole(rows.first(PER_PAGE)), waiting: found.where(waits).count, next: (cursor_of(rows[PER_PAGE - 1]) if rows.size > PER_PAGE))
      end

      # One of them, or nil.
      def find(id)
        whole(with_facts(entries.where(id: id))).first
      end

      private

      # Without those of which everything a buyer wrote was erased.
      def entries
        Inclamo::MarketplaceThread.public_entries.where(connection_id: @shops.select(:id)).where(having(texts.of_buyers.kept))
      end

      def texts
        Inclamo::MarketplacePublicText
      end

      # Buyers can read it, and nothing of the shop stands, or may stand, under what
      # one of them said last.
      def waits
        table = texts.table_name
        there_is_none = texts.sanitize_sql([<<~SQL.squish, { not_there: texts::NOT_THERE }])
          NOT EXISTS (
            SELECT 1 FROM #{table} answers
            WHERE answers.thread_id = #{table}.thread_id AND answers.author = 'shop' AND answers.state NOT IN (:not_there)
              AND (answers.written_at, answers.id) > (#{table}.written_at, #{table}.id))
        SQL
        "(NOT #{THREADS}.closed AND #{having(texts.asking.where(there_is_none))})"
      end

      def having(rows)
        "EXISTS (#{rows.where("#{texts.table_name}.thread_id = #{THREADS}.id").select('1').to_sql})"
      end

      def with_facts(rows)
        rows.select("#{THREADS}.*", "#{waits} AS waits").preload(:connection, public_texts: :user)
      end

      # The shop and the texts come with queries of their own. Whatever was removed or
      # erased since the first one is no entry any more.
      def whole(rows)
        rows.select { |row| row.connection && row.public_texts.any? { |text| !text.shop? && !text.erased? } }
      end

      def after(cursor, rows, direction)
        return rows if cursor.blank?

        time, id = CURSOR.match(cursor.to_s)&.captures
        raise InvalidCursor unless time

        rows.where("(#{THREADS}.last_message_at, #{THREADS}.id) #{direction == :asc ? '>' : '<'} (?, ?)", Time.iso8601(time), id.to_i)
      rescue ArgumentError
        raise InvalidCursor
      end

      def cursor_of(row)
        "#{row.last_message_at.utc.iso8601(6)}_#{row.id}"
      end
    end
  end
end
