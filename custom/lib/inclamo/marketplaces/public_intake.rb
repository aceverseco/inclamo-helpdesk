# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Writes down what a platform shows of the questions and reviews everybody reads
    # (capability rozetka-questions-and-reviews). Nothing here knows a conversation,
    # a contact or a message, so nothing that follows one happens: no notice, no
    # automation, no word to the AI agent.
    #
    # All that is written of an entry is written under the lock of its shop's row.
    # One of these is for one look at the platform: a reading of a list, or an entry
    # that was asked for alone.
    class PublicIntake
      # Errors of the row alone: it costs itself, not the page with the others.
      UNFIT = [ActiveRecord::RecordInvalid, ActiveRecord::RangeError, ActiveRecord::ValueTooLong].freeze

      MAX_REASON = 255

      # The letters and digits of a text. That an answer comes back sign for sign is
      # said nowhere, and one that is not known again could be sent twice.
      def self.words(text)
        text.to_s.scrub.unicode_normalize(:nfc).scan(/[[:alnum:]]+/).join(' ').presence || text.to_s.squish
      end

      def initialize(connection)
        @connection = connection
        @asked_with = connection.credential_digest
        @missed = Set.new
      end

      # The entries of a page, and where the list goes on, in one transaction.
      # Answers whether it was written: not where the shop was stopped meanwhile, or
      # got another key, which may be another shop's. What was wrong with the list is
      # not `over` with a first page that others follow: the one it stopped at, where
      # it goes on, may fail each time.
      def page!(row, page, cursor, over: true)
        written = @connection.while_connected do
          next unless @connection.credential_digest == @asked_with

          row.lock!
          page.entries.each { |entry| write(entry) }
          row.update!(cursor: cursor, failures: 0, **(over ? { problem: nil, problem_at: nil } : {}))
        end
        written.present?
      rescue ActiveRecord::RecordNotFound
        # The list went with a disconnection, and the shop was connected anew.
        false
      end

      # One entry, under the lock. Answers its row.
      def take(entry)
        thread = @connection.threads.public_entries.find_by(external_id: entry.external_id) ||
                 @connection.threads.new(site: '', kind: entry.kind, external_id: entry.external_id)
        thread.subject = entry.subject if entry.subject
        thread.closed = !entry.published?
        thread.shown_at = Time.current unless thread.shown_at&.>=(@connection.key_entered_at)
        thread.save! if thread.changed?
        rows = write_texts(thread, entry.texts)
        thread.update!(last_message_at: rows.reject(&:shop?).map(&:written_at).max || thread.last_message_at)
        thread
      end

      private

      def write(entry)
        ActiveRecord::Base.transaction(requires_new: true) { take(entry) }
      rescue *UNFIT => e
        @connection.threads.reset # Or the row would be saved with the shop's.
        name = Digest::SHA256.hexdigest(entry.external_id).first(12)
        Rails.logger.warn("[inclamo] a public text of #{@connection.platform}, connection #{@connection.id}, was left out " \
                          "as #{name}: #{e.class.name}")
      end

      def write_texts(thread, texts)
        rows = thread.public_texts.in_order.to_a
        erased_at = rows.filter_map(&:erased_at).max
        texts.each do |text|
          row = rows.find { |one| one.external_id == text.external_id } || our_answer(rows, text)
          next if row ? row.erased? : erased_too?(text, erased_at, rows)

          row ||= thread.public_texts.new(author: text.author).tap { |fresh| rows << fresh }
          write_text(row, text)
        end
        miss(rows, texts.map(&:external_id))
        rows
      end

      # Somebody's texts were erased from the entry, and this one, which was not
      # known here, was written before. A buyer's may be his too. The shop's goes as
      # it would have gone then (Erasure::MarketplaceAuthor): it stays where somebody
      # else had written, whom it may answer.
      def erased_too?(text, erased_at, rows)
        return false if erased_at.nil? || text.written_at&.after?(erased_at)

        text.author != 'shop' || rows.none? { |row| !row.shop? && !row.erased? && row.written_at <= erased_at }
      end

      # What of an answer of ours is known only here stays: who gave it, and until it
      # is decided when to look at it again.
      def write_text(row, text)
        row.assign_attributes(external_id: text.external_id, author_name: text.author_name, text: text.text || (row.text if row.ours?),
                              details: text.details, state: text.state.to_s, reason: text.reason&.first(MAX_REASON),
                              written_at: text.written_at || row.written_at || Time.current)
        row.check_at = nil unless row.in_review?
        row.save! if row.changed?
      end

      # An answer that left from here and whose name is not known: the last one with
      # the same words. Whatever has a row of its own was looked for by its name.
      def our_answer(rows, text)
        return unless text.author == 'shop'

        said = self.class.words(text.text)
        rows.reverse.find do |row|
          row.ours? && row.external_id.nil? && !row.erased? && !row.turned_down? && self.class.words(row.text) == said
        end
      end

      # A platform may drop a blocked answer from the list instead of calling it blocked.
      # An entry comes twice in one reading where something new moved it on to the
      # next page meanwhile: that is one miss.
      def miss(rows, shown)
        rows.each do |row|
          next unless row.shop? && row.in_review? && row.external_id && shown.exclude?(row.external_id)

          row.missed! if @missed.add?(row.id)
        end
      end
    end
  end
end
