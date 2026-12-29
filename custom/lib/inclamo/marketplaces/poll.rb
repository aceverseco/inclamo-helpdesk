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
    # What everybody reads of the shop comes last, in the time that is left
    # (PublicReading): it is no message to the shop and keeps none waiting. Its
    # pages have a part of the minute's calls, and where that is used up only their
    # own list waits.
    #
    # One trouble does not stop the rest. A list that fails is asked for again
    # after a longer and longer wait, the other lists keep their times; a dialog
    # that fails has a wait of its own. Only what holds for every call ends the
    # reading: the time is up, the key is refused, or the shop was stopped
    # meanwhile. Where the platform asks to slow down or shut us out, or the
    # minute's calls are used up, nothing more is asked, and what is here already
    # is filed.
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
      # What a platform may answer where the shop has no such list.
      NO_SUCH_LIST = [Error::Unauthorized, Error::Forbidden, Error::NotFound, Error::Refused].freeze

      # Nothing is read while another worker is at the shop (.not_yet). The lock
      # only saves work, and lasts longer than a reading can: the calls end
      # TIME_LIMIT after the first, or with the last one, and the files of the
      # dialog that is then filed have a limit of their own (Filing::Files).
      # Should it end before the reading does all the same, two at once lose
      # nothing and file nothing twice.
      def self.call(connection_id, feed_ids, due_at = Time.current)
        key = "inclamo:marketplace:poll:#{connection_id}"
        owner = SecureRandom.hex(8)
        return not_yet(feed_ids, due_at) unless ::Redis::Alfred.set(key, owner, nx: true, ex: LOCKED_FOR)

        begin
          new(connection_id, feed_ids, due_at).call
        ensure
          ::Redis::Alfred.delete_if_equals(key, owner)
        end
      end

      # The dispatcher has given these lists their next turn already, and the other
      # worker may be at other lists, as when public pages take long. So this turn
      # is made up for by the next dispatcher. A list that was read since it became
      # due has had it, and one that fails keeps its wait.
      def self.not_yet(feed_ids, due_at)
        lists = Inclamo::MarketplaceFeed.where(id: feed_ids, failures: 0).not_read_since(due_at)
        lists.update_all(next_poll_at: Time.current, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
        nil
      end
      private_class_method :not_yet

      def initialize(connection_id, feed_ids, due_at)
        @connection_id = connection_id
        @feed_ids = feed_ids
        @due_at = due_at
        @ends_at = now + TIME_LIMIT
        @brought = {}
        @shown = Set.new
        @stated = Set.new
        # By the key of a site (#site_of): asked for its list in this reading, gave
        # something, and does not answer at all.
        @asked = Set.new
        @answered = Set.new
        @silent = Set.new
        @held = false
      end

      def call
        return unless connected

        @connection.add_new_feeds!
        public_lists, chats = lists.partition { |_row, feed| feed.public }
        ended = catch(:over) do
          chats.each { |row, feed| list(row, feed) }
          keep_alive
          throw :over unless ShopNumber.settle!(@connection, @shown, @stated)
          waiting.each { |id, site| read(id, site_of(site)) }
          :read
        end
        go_on_at_once if ended == :time && !@held
        # What the time was not enough for has its turn with the next reading.
        catch(:over) { public_lists.each { |row, feed| public_list(row, feed) } } if ended == :read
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
        rows = @connection.feeds.where(id: @feed_ids).not_read_since(@due_at).index_by(&:key)
        Marketplaces.feeds(@connection).filter_map { |feed| [rows[feed.key], feed] if rows[feed.key] }
      end

      def list(row, feed)
        return if @held

        site = site_of(row.key)
        @asked << site
        row.update!(polled_at: Time.current)
        cursor = row.cursor
        loop do
          page = ask(site) { |adapter| adapter.list(feed, cursor: cursor) }
          Listing.new(@connection, row, page, @brought, @shown).write! || throw(:over)
          @stated.merge(page.threads.filter_map(&:account_id))
          @answered << site
          row.update!(failures: 0, next_poll_at: Pace.poll_again_at(feed)) if row.failures.positive?
          break if page.complete

          cursor = page.cursor
        end
      rescue Error::Throttled => e
        hold(e)
      rescue StandardError => e
        list_failed(row, feed, e)
      end

      def public_list(row, feed)
        return if @held

        row.update!(polled_at: Time.current)
        PublicReading.new(@connection, row, feed).call { |question| ask(nil, purpose: :public, &question) } || throw(:over)
      rescue Error::OverBudget => e
        # Public pages have a smaller part of the minute than the chats (Budget), so
        # only this list waits for the next one.
        row.update!(next_poll_at: Pace.after_throttled(e))
      rescue Error::Throttled => e
        hold(e)
      rescue StandardError => e
        list_failed(row, feed, e)
      end

      # Only this list waits longer. With another key given meanwhile, every
      # list is due at once, and what the old key met says nothing of it. One
      # that not every shop has and that has never come is no trouble: while the
      # platform refuses it, it is asked for now and then, like one the key has
      # no right to.
      def list_failed(row, feed, error)
        report("the list #{row.key}", error)
        failures = row.failures + 1
        never_given = feed.optional && row.never_given?
        problem = never_given ? Inclamo::MarketplaceFeed::NOT_GIVEN : problem(error)
        seldom = error.is_a?(Error::Forbidden) || (never_given && NO_SUCH_LIST.any? { |refusal| error.is_a?(refusal) })
        again_at = seldom ? Pace.after_missing_right : Pace.after_failures(feed, failures)
        asked_with = @connection.credential_digest
        @connection.while_connected do
          next unless @connection.credential_digest == asked_with

          row.update!(failures: failures, problem: problem, problem_at: row.since(problem), next_poll_at: again_at)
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
        return if @held || !platform.key_dies_unused? || @connection.last_success_at&.after?(UNUSED.ago)

        ask(nil, &:keep_alive)
        @connection.while_connected { @connection.update!(last_success_at: Time.current) }
      rescue Error::Throttled => e
        hold(e)
      rescue StandardError => e
        report('an answer to a call that keeps the key', e)
      end

      # Dialogs of other shops. One of them that could not be read before is no
      # trouble of this shop's.
      def passed_by
        ShopNumber.strangers(@connection, @brought.keys).tap do |ids|
          @connection.threads.where(id: ids, failures: 1..).find_each { |thread| thread.update!(failures: 0, read_after: nil) } if ids.any?
        end
      end

      # Where a platform has several sites, each has a list of its name. Nil where
      # it has one site: everything there is of the same.
      def site_of(name)
        name if platform.several_sites.include?(name)
      end

      def platform
        Marketplaces.adapter_class(@connection.platform)
      end

      # The dialogs to be read, as [id, site, ...], those of the sites that answer
      # first. The dialogs of a site whose list fails and is not asked
      # for this time wait for the list, and cost no request. One the platform gives
      # no time for is a dialog that has just been found, and not behind all it found
      # before.
      def waiting
        failing = platform.several_sites & @connection.feeds.unanswered.pluck(:key)
        dialogs = @connection.threads.waiting.due.where.not(id: passed_by).where.not(site: failing - @asked.to_a)
        longest = Inclamo::MarketplaceThread.arel_table[:last_message_at].asc.nulls_first
        dialogs = in_turn(dialogs.order(longest, :id).pluck(:id, :site, :failures, :seen_marker, :read_marker))
        answering, others = dialogs.partition { |_, site| @answered.include?(site_of(site)) }
        answering + untried_first(others)
      end

      # Of a site that has answered nothing yet, those that could be read so far. One
      # that fails each time would be taken for the silence of the whole site (#read),
      # and the others would not be asked for as long as the list does not come.
      def untried_first(dialogs)
        dialogs.partition { |_, _, failures| failures.zero? }.flatten(1)
      end

      # The oldest first, and behind those that have something new the ones of which
      # the list does not tell it: any that was never read, and then the one read
      # longest ago. All of these wait again at each reading, so in any other order
      # the last of them would never be read where the time ends before them.
      def in_turn(dialogs)
        news, others = dialogs.partition { |*, seen, _| platform.turn_of(seen).nil? }
        news + others.sort_by.with_index { |(*, read), place| [platform.turn_of(read) || -Float::INFINITY, place] }
      end

      # The marker is taken before the messages are: what the platform shows
      # later is not among them.
      def read(id, site)
        return if @silent.include?(site)

        thread = Inclamo::MarketplaceThread.waiting.find_by(id: id) || return
        marker = thread.seen_marker
        reading = reading_of(thread, site) || return
        messages = unerased(thread, reading.messages)
        hides_some = reading.short && hides_some?(thread, messages, reading.short)
        learn(thread, messages, reading.buyer)
        messages_of_marker = counted(thread, messages, reading.short)
        filed = file(thread, messages, reading.buyer)
        raise Error::InvalidResponse, 'more was written than is shown' if hides_some
        return put_off(id) unless filed

        thread.read!(marker, closed: reading.closed, messages: messages_of_marker)
      rescue Error::Throttled => e
        hold(e)
      rescue StandardError => e
        # While the platform, or a site of it, answers nothing at all, that says
        # nothing of a dialog, and the others there are not asked for.
        return @silent << site if e.is_a?(Error) && @answered.exclude?(site)

        report("dialog #{id}", e)
        e.is_a?(Error::NotFound) ? pass_over(id) : put_off(id)
      end

      # The platform had something new in a dialog and now says it has no such
      # dialog. Asking on would name a trouble for ever that nobody can end, so
      # after as many tries as a message has that cannot be read, this counts as
      # one: the conversation says so, once until something else comes into it.
      def pass_over(id)
        thread = Inclamo::MarketplaceThread.find_by(id: id) || return
        marker = thread.seen_marker
        latest = thread.message_keys.received.maximum(:chatwoot_message_id)
        lost = Values::RemoteMessage.new(external_id: "?gone:#{latest}", author: :system, text: nil, label: nil, files: [], written_at: Time.current,
                                         edited_at: nil, delivery: nil, reason: nil, subject: nil, unreadable: true)
        file(thread, [lost], nil) ? thread.read!(marker) : put_off(id)
      rescue StandardError => e
        report("the end of dialog #{id}", e)
        put_off(id)
      end

      # The platform wrote of something new and does not show all of it: the dialog
      # goes on waiting, and the settings page names the trouble. A reply of ours is
      # nothing new, but it is one `more` that the platform counts.
      def hides_some?(thread, messages, more)
        Sending::OwnReplies.new(thread, platform).read_back!(messages)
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
        filed = heeding(site_of(thread.site)) { Filing.call(thread, messages: messages, buyer: buyer) }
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

      # Nil where the platform would have to be asked and is not to be.
      def reading_of(thread, site)
        brought = @brought[thread.id]
        if brought && brought.marker == thread.seen_marker && enough?(thread, brought)
          throw :over, :time if now >= @ends_at
          return Values::Reading.new(messages: brought.messages, closed: thread.closed, buyer: brought.buyer)
        end
        return if @held

        from = thread.read_from
        reading = ask(site) { |adapter| adapter.read(thread, since: from) }
        @answered << site
        brought ? completed(reading, brought) : reading
      end

      # What only the list told: the buyer, and a message that was corrected
      # after others were written, from before the time this reading begins at.
      def completed(reading, brought)
        shown = reading.messages.to_set(&:external_id)
        corrected = brought.messages.select { |one| one.edited_at && shown.exclude?(one.external_id) }
        reading.with(messages: corrected + reading.messages, buyer: reading.buyer || brought.buyer)
      end

      # Whether what the list brought is all that Filing needs. It is not where
      # the dialog may have a past to show: one that has nothing here yet and is
      # opened now, or one that went on while the shop was disconnected. Nor is
      # it while a message is being tried again, or while the platform is not to be
      # asked for a file. (And where another worker has seen more of the dialog
      # meanwhile, what this one's list brought is not all there is: #reading_of.)
      def enough?(thread, brought)
        return false if thread.message_keys.tried.exists? || (@held && brought.messages.any? { |one| one.files.present? })

        started_at = @connection.started_at
        if thread.conversation_id
          filed_until = thread.filed_until
          filed_until.present? && filed_until >= started_at
        else
          thread.begun? || brought.messages.none? { |one| one.written_at >= started_at && platform.opens_conversation?(one) }
        end
      end

      def unerased(thread, messages)
        erased_at = thread.erased_at
        erased_at ? messages.select { |message| message.written_at > erased_at } : messages
      end

      # One call to the platform, or the end of this reading.
      def ask(site, purpose: :poll, &)
        throw :over, :time if now >= @ends_at
        throw :over unless connected

        heeding(site) { Marketplaces.with_fresh_token(@connection, purpose: purpose, &) }
      end

      # Another site that has just taken the key shows that it is good.
      def heeding(site)
        yield
      rescue Error::Unauthorized => e
        raise if site && (@answered - [site]).any?
        raise unless RefusedKey.sure?(@connection, site, purpose: :poll)

        report('anything more', e)
        @connection.refuse!
        throw :over
      end

      # The platform is not asked again in this reading.
      def hold(error)
        report('anything more', error) unless error.is_a?(Error::OverBudget)
        put_off_all(Pace.after_throttled(error))
        @held = true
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
