# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Writes down one page of a list (capability marketplace-inbound): what the
    # platform showed of each dialog and where the list goes on, in one
    # transaction. So a dialog that was seen is either waiting in our table or
    # shown again by the next page, and what follows may stop anywhere.
    #
    # Until a list was read to its end once (`baseline_at`), its dialogs are
    # taken as they are: only one with a message since the shop was connected
    # waits to be read. The others are the shop's past.
    class Listing
      # What a page brought of a dialog's messages, and how far that reaches: the
      # marker written down with them.
      Brought = Data.define(:messages, :buyer, :marker) do
        def merge(other)
          other.with(messages: (messages + other.messages).uniq(&:external_id), buyer: other.buyer || buyer)
        end
      end

      # `brought` is filled with thread id => Brought, or nil for a dialog whose
      # messages have to be asked for: the page has only the latest, and earlier
      # ones were not filed. `shown` gets the ids of all the page's dialogs, also
      # of those with nothing new.
      def initialize(connection, row, page, brought, shown = Set.new)
        @connection = connection
        @asked_with = connection.credential_digest
        @row = row
        @page = page
        @brought = brought
        @shown = shown
      end

      # Whether it was written: false when the shop was stopped meanwhile, or got
      # another key, which may be another shop's.
      def write!
        written = @connection.while_connected do
          next unless @connection.credential_digest == @asked_with

          @row.lock!
          @page.threads.each { |summary| write(summary) }
          @row.update!(cursor: @page.cursor, problem: @page.problem, problem_at: @row.since(@page.problem),
                       baseline_at: @row.baseline_at || (Time.current if @page.complete))
          @connection.update!(last_success_at: Time.current)
        end
        written.present?
      rescue ActiveRecord::RecordNotFound
        # The list went with a disconnection, and the shop was connected anew.
        false
      rescue StandardError
        as_it_was!
        raise
      end

      private

      # A page that was not written is asked for again. So the records forget it
      # too: whatever is saved of them next would take the list past it.
      def as_it_was!
        [@connection, @row].each(&:restore_attributes)
        @connection.threads.reset
      end

      # In a savepoint: a dialog whose row the table does not take costs itself,
      # not the page with everybody else's messages.
      def write(summary)
        ActiveRecord::Base.transaction(requires_new: true) { see(summary) }
      rescue ActiveRecord::RecordInvalid, ActiveRecord::RangeError, ActiveRecord::ValueTooLong => e
        leave_out(summary, e)
      end

      def see(summary)
        thread = known[key(summary)] || build(summary)
        thread.shown_at = Time.current unless thread.shown_at&.>=(@connection.key_entered_at)
        write_news(thread, summary)
        thread.save! if thread.changed?
        @shown << thread.id
      end

      def write_news(thread, summary)
        return if nothing_new?(thread, summary)

        waited = thread.waiting?
        late = thread.seen_marker == summary.marker
        note(thread, summary, waited)
        thread.read_marker = summary.marker if past?(summary) && !waited
        thread.read_marker = nil if late
        thread.save!
        bring(thread, summary, waited)
      end

      # The platform shows what it showed before, or only what was written
      # before the buyer was erased: that must not bring the buyer back.
      def nothing_new?(thread, summary)
        return false if thread.new_record?
        return thread.waiting? || !late?(thread, summary) if thread.seen_marker == summary.marker

        erased_at = thread.erased_at if thread.buyer_id.nil? && summary.last_message_at
        erased_at.present? && summary.last_message_at <= erased_at
      end

      # A message may be shown later than one that was written after it, and then
      # the last one, and with it the marker, is what it was. So where the page
      # brings the messages, one that has no key here is new all the same. So is
      # one that was corrected after its text was taken here.
      def late?(thread, summary)
        missing = summary.messages.to_a.select { |one| to_be_filed?(thread, one) }
        return false if missing.empty?

        erased_at = thread.erased_at
        erased_at.nil? || missing.any? { |one| one.written_at > erased_at }
      end

      # The lines of a machine get no key until somebody writes.
      def to_be_filed?(thread, message)
        key = keys[[thread.id, message.external_id]]
        return key.behind?(message) if key
        return false if message.written_at < @connection.started_at

        thread.conversation_id.present? || message.unreadable || adapter.opens_conversation?(message)
      end

      # The messages of this page that are here already, by [row of the dialog, id].
      def keys
        @keys ||= begin
          ids = @page.threads.flat_map { |summary| summary.messages.to_a.map(&:external_id) }
          Inclamo::MarketplaceMessageKey.where(thread_id: known.values.filter_map(&:id), external_id: ids)
                                        .index_by { |key| [key.thread_id, key.external_id] }
        end
      end

      def adapter
        Marketplaces.adapter_class(@connection.platform)
      end

      # Its messages cannot be filed anywhere, so the settings page says that one
      # was left out, as it does of a message that was passed over: a row and a
      # key under names of ours stand for it.
      def leave_out(summary, error)
        known.delete(key(summary))
        @connection.threads.reset # Or the row would be saved with the shop's.
        name = name_of_ours(summary.external_id)
        Rails.logger.warn("[inclamo] a dialog of #{@connection.platform}, connection #{@connection.id}, was left out as #{name}: #{error.class.name}")
        thread = @connection.threads.create_with(shown_at: Time.current)
                            .find_or_create_by!(site: summary.site.to_s, kind: summary.kind, external_id: name)
        thread.message_keys.create_with(kind: 'skipped', reason: Inclamo::MarketplaceMessageKey::PASSED_OVER)
              .find_or_create_by!(external_id: name_of_ours(summary.marker))
      end

      def name_of_ours(text)
        "?#{Digest::SHA256.hexdigest(text.to_s).first(32)}"
      end

      # Pages overlap, so a later one may end where the dialog was read up to.
      # What an earlier page showed between is not filed yet: a dialog that
      # waits goes on waiting.
      def note(thread, summary, waited)
        thread.seen_marker = summary.marker unless waited && summary.marker == thread.read_marker
        # Somebody wrote again: that does not wait for the next try of what failed before.
        thread.read_after = nil
        thread.last_message_at = [thread.last_message_at, summary.last_message_at].compact.max
        return if erased_undated?(thread, summary)

        thread.buyer_id = summary.buyer.key if summary.buyer
        thread.subject = summary.subject if summary.subject
      end

      # The buyer was erased, and the list does not tell when somebody wrote last.
      # The reading of the dialog finds out, and brings him back only with a
      # message that is newer.
      def erased_undated?(thread, summary)
        summary.last_message_at.nil? && thread.buyer_id.nil? && thread.erased_at.present?
      end

      def past?(summary)
        @row.baseline_at.nil? && !(summary.last_message_at && summary.last_message_at >= @connection.started_at)
      end

      def bring(thread, summary, waited)
        latest = Brought.new(messages: summary.messages, buyer: summary.buyer, marker: thread.seen_marker) if summary.messages
        # An earlier page of this reading brought the ones before.
        earlier = @brought.fetch(thread.id) { waited ? nil : Brought.new(messages: [], buyer: nil, marker: nil) }
        @brought[thread.id] = (earlier.merge(latest) if earlier && latest)
      end

      def known
        @known ||= @connection.threads.where(external_id: @page.threads.map(&:external_id)).index_by { |thread| key(thread) }
      end

      def key(dialog)
        [dialog.site.to_s, dialog.kind, dialog.external_id]
      end

      def build(summary)
        known[key(summary)] = @connection.threads.new(site: summary.site.to_s, kind: summary.kind, external_id: summary.external_id)
      end
    end
  end
end
