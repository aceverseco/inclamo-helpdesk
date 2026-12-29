# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # One reading of a shop (capability marketplace-inbound), in two steps with
    # a mark between them. First the lists that are due: which dialogs have
    # something new is written down together with the place to go on from
    # (Listing). Then every dialog that waits, the oldest first: its messages
    # are filed (Filing), and the dialog is marked as read up to there. The
    # process may stop after any line. What was seen and not filed still waits
    # in our table, and what is filed twice over is kept out by its key.
    #
    # One trouble does not stop the rest. A list that fails is asked for again
    # after a longer and longer wait, the other lists keep their times; a dialog
    # that fails has a wait of its own. Only what holds for every call ends the
    # reading: the time is up, the platform asks to slow down or shut us out,
    # the minute's calls are used up, the key is refused, or the shop was
    # stopped meanwhile.
    class Poll
      TIME_LIMIT = 30 # seconds for all the calls together
      LOCKED_FOR = 90 # seconds
      # A dialog without a conversation is read from so far back.
      PAST = 30.days
      # And one with a conversation from a little before its last message: one
      # that was written earlier may be shown later.
      OVERLAP = 1.hour
      # A key that dies without use is used when no list came for so long.
      UNUSED = 6.hours

      # Nothing happens while another worker is at the shop. The lock only saves
      # work, and lasts longer than a reading can: the calls end TIME_LIMIT after
      # the first, or with the last one, and the files of the dialog that is then
      # filed have a limit of their own (Filing::Files). Should it end before the
      # reading does all the same, two at once lose nothing and file nothing
      # twice.
      def self.call(connection_id, feed_ids, due_at = Time.current)
        key = "inclamo:marketplace:poll:#{connection_id}"
        owner = SecureRandom.hex(8)
        return unless ::Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)

        begin
          new(connection_id, feed_ids, due_at).call
        ensure
          ::Redis::Alfred.delete_if_equals(key, owner)
        end
      end

      def initialize(connection_id, feed_ids, due_at)
        @connection_id = connection_id
        @feed_ids = feed_ids
        @due_at = due_at
        @ends_at = now + TIME_LIMIT
        @brought = {}
        @shown = Set.new
        @answered = false
      end

      def call
        return unless connected

        ended = catch(:over) do
          lists.each { |row, feed| list(row, feed) }
          keep_alive
          throw :over unless ShopNumber.settle!(@connection, @shown)
          @connection.threads.waiting.due.order(:last_message_at, :id).pluck(:id).each { |id| read(id) }
          nil
        end
        go_on_at_once if ended == :time
        @connection.note_troubles!
        nil
      end

      private

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # The shop as it is at this moment, or nil when it is not to be asked: it
      # was disconnected or refused, or its account is suspended.
      def connected
        found = Inclamo::MarketplaceConnection.readable.find_by(id: @connection_id)
        @connection = found if found
      end

      # The lists this reading is for. One that was read since it became due had
      # its turn in an earlier job of a queue that is behind.
      def lists
        rows = @connection.feeds.where(id: @feed_ids)
        rows = rows.where(polled_at: nil).or(rows.where(polled_at: ...@due_at)).index_by(&:key)
        Marketplaces.adapter_class(@connection.platform).feeds(@connection).filter_map { |feed| [rows[feed.key], feed] if rows[feed.key] }
      end

      def list(row, feed)
        row.update!(polled_at: Time.current)
        cursor = row.cursor
        loop do
          page = ask { |adapter| adapter.list(feed, cursor: cursor) }
          Listing.new(@connection, row, page, @brought, @shown).write! || throw(:over)
          @answered = true
          row.update!(failures: 0, next_poll_at: Pace.poll_again_at(feed)) if row.failures.positive?
          break if page.complete

          cursor = page.cursor
        end
      rescue StandardError => e
        list_failed(row, feed, e)
      end

      # Only this list waits longer. With another key given meanwhile, every
      # list is due at once, and what the old key met says nothing of it.
      def list_failed(row, feed, error)
        report("the list #{row.key}", error)
        failures = row.failures + 1
        again_at = error.is_a?(Error::Forbidden) ? Pace.after_missing_right : Pace.after_failures(feed, failures)
        asked_with = @connection.credential_digest
        @connection.while_connected do
          next unless @connection.credential_digest == asked_with

          row.update!(failures: failures, problem: problem(error), next_poll_at: again_at)
        end
      end

      def problem(error)
        case error
        when Error::Forbidden then error.problem.to_s
        when Error then 'no_answer'
        else 'other'
        end
      end

      # For the hours in which no list comes: until one does, or this call does,
      # the platform counts the key as not used. When it fails too, the next
      # reading tries again; only the refusal of the key itself stops the shop.
      def keep_alive
        return unless Marketplaces.adapter_class(@connection.platform).key_dies_unused?
        return if @connection.last_success_at&.after?(UNUSED.ago)

        ask(&:keep_alive)
        @connection.while_connected { @connection.update!(last_success_at: Time.current) }
      rescue StandardError => e
        report('an answer to a call that keeps the key', e)
      end

      # The marker is taken before the messages are: what the platform shows
      # later is not among them.
      def read(id)
        thread = Inclamo::MarketplaceThread.waiting.find_by(id: id) || return
        marker = thread.seen_marker
        reading = reading_of(thread)
        messages = unerased(thread, reading.messages)
        hides_some = reading.short && hides_some?(thread, messages, reading.short)
        learn(thread, messages, reading.buyer)
        messages_of_marker = counted(thread, messages, reading.short)
        filed = file(thread, messages, reading.buyer)
        raise Error::InvalidResponse, 'more was written than is shown' if hides_some
        return put_off(id) unless filed

        thread.read!(marker, closed: reading.closed, messages: messages_of_marker)
      rescue StandardError => e
        # While the platform answers nothing at all, that says nothing of a dialog.
        throw :over if e.is_a?(Error) && !@answered

        report("dialog #{id}", e)
        put_off(id)
      end

      # The platform wrote of something new and does not show all of it: the dialog
      # goes on waiting, and the settings page names the trouble. A reply of ours is
      # nothing new, but it is one `more` that the platform counts.
      def hides_some?(thread, messages, more)
        Sending::OwnReplies.new(thread, Marketplaces.adapter_class(@connection.platform)).read_back!(messages)
        thread.news_among(messages) < (more == true ? 1 : more)
      end

      # Without the latest of them where the platform shows more new ones than it
      # counted: they came after the marker did, and the next one counts them.
      def counted(thread, messages, more)
        return messages unless more.is_a?(Integer)

        news = thread.news(messages)
        messages - news.last([news.size - more, 0].max)
      end

      # The reading ends where copying the files took the time there was, or where
      # the shop was stopped meanwhile.
      def file(thread, messages, buyer)
        filed = heeding { Filing.call(thread, messages: messages, buyer: buyer) }
        throw :over, (:time if filed == :more) if [:more, nil].include?(filed)
        filed
      end

      # Read anew: a filing that broke off may have left its own changes on the
      # record it was given.
      def put_off(id)
        Inclamo::MarketplaceThread.find_by(id: id)&.put_off!
      end

      # What only the messages tell of the dialog. A list that names a subject
      # has the latest one, so it is not replaced here.
      def learn(thread, messages, buyer)
        return if messages.empty?

        subject = messages.filter_map(&:subject).last if thread.subject_type.nil?
        thread.subject = subject if subject
        thread.buyer_id = buyer.key if buyer
        thread.save!
      end

      def reading_of(thread)
        brought = @brought[thread.id]
        if brought && brought.marker == thread.seen_marker && enough?(thread, brought)
          throw :over, :time if now >= @ends_at
          return Values::Reading.new(messages: brought.messages, closed: thread.closed, buyer: brought.buyer)
        end

        from = thread.read_from
        reading = ask { |adapter| adapter.read(thread, since: from) }
        @answered = true
        reading.buyer || brought.nil? ? reading : reading.with(buyer: brought.buyer)
      end

      # Whether what the list brought is all that Filing needs. It is not where
      # the dialog may have a past to show: one that has nothing here yet and is
      # opened now, or one that went on while the shop was disconnected. Nor is
      # it while a message is being tried again. (And where another worker has
      # seen more of the dialog meanwhile, what this one's list brought is not all
      # there is: #reading_of.)
      def enough?(thread, brought)
        return false if thread.message_keys.tried.exists?

        started_at = @connection.started_at
        if thread.conversation_id
          filed_until = thread.filed_until
          filed_until.present? && filed_until >= started_at
        else
          platform = Marketplaces.adapter_class(@connection.platform)
          thread.begun? || brought.messages.none? { |one| one.written_at >= started_at && platform.opens_conversation?(one) }
        end
      end

      def unerased(thread, messages)
        erased_at = thread.erased_at
        erased_at ? messages.select { |message| message.written_at > erased_at } : messages
      end

      # One call to the platform, or the end of this reading.
      def ask(&)
        throw :over, :time if now >= @ends_at
        throw :over unless connected

        heeding { Marketplaces.with_fresh_token(@connection, purpose: :poll, &) }
      end

      def heeding
        yield
      rescue Error::Unauthorized => e
        report('nothing more', e)
        @connection.refuse!
        throw :over
      rescue Error::Throttled => e
        report('nothing more', e) unless e.is_a?(Error::OverBudget)
        put_off_all(Pace.after_throttled(e))
        throw :over
      end

      # Every list of the shop waits: none of them comes before the time a
      # platform named, whatever its own time was.
      # rubocop:disable Rails/SkipsModelValidations
      def put_off_all(time)
        feeds = @connection.feeds
        feeds.where(next_poll_at: nil).or(feeds.where(next_poll_at: ...time)).update_all(next_poll_at: time, updated_at: Time.current)
      end

      # More was there than the time allowed: the next dispatcher takes the shop
      # again. A list that failed keeps its wait.
      def go_on_at_once
        @connection.feeds.where(id: @feed_ids, failures: 0).update_all(next_poll_at: Time.current, updated_at: Time.current)
      end
      # rubocop:enable Rails/SkipsModelValidations

      # Our own errors say nothing of a key or a buyer. The message of any other
      # may quote what somebody wrote.
      def report(what, error)
        words = error.is_a?(Error) ? "#{error.class.name}: #{error.message}" : "#{error.class.name} at #{error.backtrace&.first}"
        Rails.logger.warn("[inclamo] #{@connection.platform} of connection #{@connection_id} did not give #{what}: #{words}")
      end
    end
  end
end
