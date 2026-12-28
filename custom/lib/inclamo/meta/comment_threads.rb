# frozen_string_literal: true

module Inclamo
  module Meta
    # The threads of a member's sources, newest first, and how many there are
    # of each kind (capability meta-comment-workspace). A row, the filter that
    # finds it and the number beside the filter are one condition of the same
    # query, so they never tell different things.
    class CommentThreads
      class InvalidCursor < StandardError; end

      PER_PAGE = 25
      FILTERS = %w[all needs_reply answered hidden drafts handed].freeze
      QUERY_LIMIT = 200 # characters
      # The time and the id of the last row of a page: a thread that moves up
      # meanwhile neither repeats a row further on nor hides one.
      CURSOR = /\A(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z)_(\d{1,18})\z/
      # What is searched, with its line breaks and other gaps as one space each,
      # as they are in the question.
      SAID = %w[inclamo_meta_comment_threads.author_name inclamo_meta_comment_posts.caption said.text].map do |column|
        "regexp_replace(#{column}, '[\\s\\u00a0\\u2007\\u202f]+', ' ', 'g') ILIKE :pattern"
      end
      FOUND = <<~SQL.squish.freeze
        #{SAID.first(2).join(' OR ')} OR EXISTS (
          SELECT 1 FROM inclamo_meta_comments said
          WHERE said.thread_id = inclamo_meta_comment_threads.id AND said.state <> 'deleted' AND #{SAID.last})
      SQL

      # `rows` have the answers to the filters beside their own columns.
      Page = Struct.new(:rows, :counts, :next, keyword_init: true)

      # `sources`: the Inclamo::Meta::Source the member sees now, or those of
      # them that were asked for.
      def initialize(account_id, sources)
        @threads = MetaCommentThread.of_sources(account_id, sources)
      end

      def page(filter: 'all', query: nil, cursor: nil)
        found = matching(query).where(conditions.fetch('all'))
        rows = after(cursor, found.where(conditions.fetch(filter))).order(last_comment_at: :desc, id: :desc).limit(PER_PAGE + 1)
        rows = with_facts(rows).to_a
        shown = rows.first(PER_PAGE)
        Page.new(rows: shown, counts: counts(found), next: (cursor_of(shown.last) if rows.size > shown.size))
      end

      # One of them, or nil; also one whose comments are all deleted.
      def find(id)
        with_facts(@threads.where(id: id)).first
      end

      # A shopper's comment in one of them, or nil. The store's own are not acted on.
      def comment(id)
        MetaComment.where(thread_id: @threads.select(:id)).where.not(kind: 'store').find_by(id: id)
      end

      # One of the AI's turns in them, or nil.
      def turn(id)
        MetaCommentTurn.where(thread_id: @threads.select(:id)).find_by(id: id)
      end

      private

      # { filter => SQL }. A hidden question nobody answered is not waiting,
      # and it is not answered either. Handed to people is what still waits for
      # them: with an answer it leaves by itself.
      def conditions
        @conditions ||= begin
          waiting = having(MetaComment.waiting)
          answered = having(MetaComment.where(kind: 'question').where.not(state: 'deleted').where.not(answered_at: nil))
          {
            'all' => having(MetaComment.where.not(state: 'deleted')), 'needs_reply' => waiting,
            'answered' => "(#{answered} AND NOT #{waiting})", 'hidden' => having(MetaComment.where(state: 'hidden')),
            'drafts' => having(MetaCommentTurn.where(state: 'draft')), 'handed' => "(inclamo_meta_comment_threads.owner <> 'ai' AND #{waiting})"
          }
        end
      end

      def having(rows)
        "EXISTS (#{rows.where("#{rows.table_name}.thread_id = inclamo_meta_comment_threads.id").select('1').to_sql})"
      end

      def with_facts(rows)
        facts = conditions.except('all').map { |name, condition| "#{condition} AS #{name}" }
        rows.select('inclamo_meta_comment_threads.*', *facts).preload(:source, :post, :assignee)
      end

      def counts(found)
        numbers = conditions.values.map { |condition| Arel.sql("COUNT(*) FILTER (WHERE #{condition})") }
        # Without any source nothing is asked, and nothing comes back.
        conditions.keys.zip(found.pick(*numbers) || []).to_h { |filter, number| [filter, number.to_i] }
      end

      def matching(query)
        # No database takes the null character.
        text = query.to_s.delete("\u0000").squish.first(QUERY_LIMIT)
        return @threads if text.empty?

        @threads.joins(:post).where(FOUND, pattern: "%#{MetaCommentThread.sanitize_sql_like(text)}%")
      end

      def after(cursor, rows)
        return rows if cursor.blank?

        time, id = CURSOR.match(cursor.to_s)&.captures
        raise InvalidCursor unless time

        rows.where('(inclamo_meta_comment_threads.last_comment_at, inclamo_meta_comment_threads.id) < (?, ?)', Time.iso8601(time), id.to_i)
      rescue ArgumentError
        raise InvalidCursor
      end

      def cursor_of(row)
        "#{row.last_comment_at.utc.iso8601(6)}_#{row.id}"
      end
    end
  end
end
