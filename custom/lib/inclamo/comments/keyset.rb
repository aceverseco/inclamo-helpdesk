# frozen_string_literal: true

module Inclamo
  module Comments
    # A page of a list ordered by a time, the newest first, that goes on after a
    # cursor (capability social-comments). The cursor is the last row's time and
    # id, so rows that arrive meanwhile neither repeat a page nor skip one.
    #
    #   rows, page = Inclamo::Comments::Keyset.page(scope, time: 'posts.active_at', id: 'posts.id', after: params[:after], size: 20)
    #
    # `time` and `id` are SQL of ours, never a request's; each row must answer
    # `keyset_time` when the time is not one of its columns.
    module Keyset
      CURSOR = /\A(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{6}Z)_(\d{1,18})\z/
      # Where rows without a time stand: at the end.
      NEVER = "'1970-01-01 00:00:00'::timestamp"

      module_function

      # [rows, { has_more:, cursor: }]. A cursor of another shape starts anew.
      def page(scope, time:, id:, after:, size:)
        moment = "COALESCE(#{time}, #{NEVER})"
        rows = scope.select(scope.klass.arel_table[Arel.star], "#{moment} AS keyset_time")
                    .order(Arel.sql("#{moment} DESC, #{id} DESC")).limit(size + 1)
        seen = seen(after)
        rows = rows.where("(#{moment}, #{id}) < (?::timestamp, ?)", *seen) if seen
        rows = rows.to_a
        more = rows.size > size
        rows = rows.first(size)
        [rows, { has_more: more, cursor: (cursor(rows.last) if more) }]
      end

      # The time and the id of a cursor, or nil when it is none of ours.
      def seen(after)
        time, id = CURSOR.match(after.to_s)&.captures
        [Time.iso8601(time).utc.iso8601(6), id.to_i] if time
      rescue ArgumentError
        nil
      end

      def cursor(row)
        "#{row.keyset_time.utc.iso8601(6)}_#{row.id}"
      end
    end
  end
end
