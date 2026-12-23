# frozen_string_literal: true

module Inclamo
  module Meta
    # Gets the pages of listings for one answer of the gallery: from the
    # minute's memory, or from Meta, within a number of calls and a time that
    # a person waits for and a web request survives.
    class PageReader
      CALLS = 12
      TIME_LIMIT = 10 # seconds for all the calls together
      # A call is not begun with less time left than Meta usually takes.
      LEAST_TIME = 2
      KEPT_FOR = 60 # seconds
      # A failure that may pass is remembered too, for the whole listing: more
      # calls only prolong a limit, and each one Meta leaves without an answer
      # holds a thread of the web process for all of its time.
      FAILURE_KEPT_FOR = { Error::RATE_LIMITED => 60, Error::UNAVAILABLE => 15 }.freeze # seconds
      # No answer within less time than this says little about Meta.
      FAIR_TIME = 5

      # `fresh` asks Meta even for what is remembered.
      def initialize(fresh: false)
        @fresh = fresh
        @client = Client.new
        @calls = 0
        @deadline = now + TIME_LIMIT
      end

      # Reads the page in hand of each feed, all at the same time. Answers the
      # feeds the calls were enough for.
      def open(feeds)
        missing = feeds.reject { |feed| recall(feed) }
        asked = missing.first(CALLS)
        @calls += asked.size
        limit = time_left
        # The threads only wait for Meta: the database and Redis stay with this one.
        answers = asked.map { |feed| request(feed, limit) }.map { |request| Thread.new { ask(request) } }.map(&:value)
        asked.zip(answers) { |feed, answer| settle(feed, answer, limit) }
        feeds - missing.drop(CALLS)
      end

      # Reads a feed's next page. False when no call is left for it.
      def read(feed)
        feed.turn
        return true if recall(feed)

        limit = time_left
        return false if @calls >= CALLS || limit < LEAST_TIME

        @calls += 1
        settle(feed, ask(request(feed, limit)), limit)
        true
      end

      private

      def request(feed, time_limit)
        listing = feed.listing
        [listing.path, { fields: listing.fields, token: listing.source.token, after: feed.after, time_limit: time_limit }]
      end

      # Meta's page, or the error in its place.
      def ask((path, options))
        @client.page(path, **options)
      rescue Error => e
        e
      end

      # The connection is left as it is after a refusal: marking it writes to
      # the administrators and stops the Page's messages, which may well work.
      def settle(feed, answer, time_limit)
        if answer.is_a?(Error)
          Rails.logger.warn("Inclamo: #{feed.listing.key} was not read. #{answer.message}")
          remember_failure(feed, answer) unless answer.timed_out? && time_limit < FAIR_TIME
          feed.fail(answer)
        else
          ::Redis::Alfred.setex(page_key(feed), answer.to_h.to_json, KEPT_FOR)
          ::Redis::Alfred.delete(failure_key(feed))
          feed.receive(answer)
        end
      end

      def remember_failure(feed, error)
        ::Redis::Alfred.setex(failure_key(feed), error.status, FAILURE_KEPT_FOR.fetch(error.status)) if error.transient?
      end

      # Gives the feed what is remembered for it, if anything: its page, or
      # that the listing could not be read a moment ago.
      def recall(feed)
        return false if @fresh

        if (page = ::Redis::Alfred.get(page_key(feed)))
          feed.receive(Client::Page.new(**JSON.parse(page).symbolize_keys))
        elsif (status = ::Redis::Alfred.get(failure_key(feed)))
          feed.fail(Error.new(status))
        else
          return false
        end
        true
      end

      def page_key(feed)
        memory_key('page', feed, feed.after)
      end

      def failure_key(feed)
        memory_key('failure', feed)
      end

      # Another token may see other things: its digest is part of the name.
      def memory_key(what, feed, *more)
        source = feed.listing.source
        digest = Digest::SHA256.hexdigest([source.token, *more].to_json)
        "inclamo:meta:#{what}:#{source.inbox.channel_id}:#{feed.listing.key}:#{digest}"
      end

      def time_left
        @deadline - now
      end

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
