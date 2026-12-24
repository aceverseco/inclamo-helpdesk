# frozen_string_literal: true

module Inclamo
  module Meta
    # How much the AI may do under posts by itself (capability
    # meta-comment-dispatch): the operator's word for the whole installation,
    # which no account sees or changes. While a part of it is missing no reply
    # is sent by itself. Nothing is counted apart: a place is taken by the turn
    # that is being sent, in the same write, so one that was cut off neither
    # loses its place nor holds it twice.
    class CommentLimits
      VARIABLE = 'INCLAMO_META_COMMENT_LIMITS'
      # Replies the AI sends by itself in an hour, under one post and in one
      # account; the seconds between two of an account; questions to the AI
      # service of one account in an hour and in a day.
      PARTS = %w[post_hour account_hour apart_seconds turns_hour turns_day].freeze

      # When the next reply may go, why not now, and whether that holds for the
      # whole account or for this post alone.
      Wait = Struct.new(:until, :problem, :post_only, keyword_init: true)

      # The limits in force, or nil.
      def self.current
        given = ENV.fetch(VARIABLE, '').split(',').to_h do |part|
          name, value = part.split('=', 2).map(&:strip)
          [name, Integer(value.to_s, 10, exception: false)]
        end
        parts = given.slice(*PARTS)
        new(parts) if parts.size == PARTS.size && parts.values.all? { |value| value&.positive? }
      end

      # Runs the block while nobody else takes a place in the account, in one
      # transaction. A thread is locked under it, never around it.
      def self.alone(account_id, &)
        key = Digest::SHA256.hexdigest("inclamo-meta-comment-limits:#{account_id}").first(15).to_i(16)
        ApplicationRecord.transaction do
          ApplicationRecord.connection.execute("SELECT pg_advisory_xact_lock(#{key})")
          ApplicationRecord.uncached(&)
        end
      end

      def initialize(parts)
        @parts = parts
      end

      # What the next reply under the post has to wait for; nil when it may go
      # now. For whoever is `alone`.
      def wait_for(thread)
        sent = replies_of(thread.account_id)
        latest = sent.map(&:last).max
        of_hour = sent.select { |_, time| time > 1.hour.ago }
        whole = [free_at(of_hour.map(&:last), 'account_hour', 1.hour), (latest + apart if latest)].compact.max
        of_post = free_at(of_hour.select { |post_id, _| post_id == thread.post_id }.map(&:last), 'post_hour', 1.hour)
        [Wait.new(until: whole, problem: 'limit_reached'), Wait.new(until: of_post, problem: 'limit_reached', post_only: true)]
          .find { |wait| wait.until&.future? }
      end

      # The same for one more question to the AI service: a time, or nil.
      def asking_waits_until(account_id)
        asked = asked_in(account_id)
        [free_at(of_last_hour(asked), 'turns_hour', 1.hour), free_at(asked, 'turns_day', 1.day)].compact.max
      end

      # How many questions it may be asked now.
      def places_to_ask(account_id)
        asked = asked_in(account_id)
        [@parts['turns_hour'] - of_last_hour(asked).size, @parts['turns_day'] - asked.size].min.clamp(0..)
      end

      private

      def apart
        @parts['apart_seconds'].seconds
      end

      def of_last_hour(times)
        times.select { |time| time > 1.hour.ago }
      end

      def asked_in(account_id)
        MetaCommentTurn.of_account(account_id).where(created_at: 1.day.ago..).pluck(:created_at)
      end

      # [post, when] of each reply that nobody approved: those of the last hour,
      # or as far back as two are to be apart, and those being sent now. One of
      # which Meta said nothing may be out.
      def replies_of(account_id)
        time = 'GREATEST(inclamo_meta_comment_actions.updated_at, inclamo_meta_comment_turns.due_at)'
        MetaCommentTurn.joins(:thread).left_joins(:action).where(state: %w[sending sent unknown])
                       .where(inclamo_meta_comment_threads: { account_id: account_id }, inclamo_meta_comment_actions: { user_id: nil })
                       .where("#{time} > ?", [1.hour, apart].max.ago).pluck('inclamo_meta_comment_threads.post_id', Arel.sql(time))
      end

      # When the last so many of them are over, or nil while there is a place.
      def free_at(times, part, span)
        limit = @parts.fetch(part)
        times.sort[-limit] + span if times.size >= limit
      end
    end
  end
end
