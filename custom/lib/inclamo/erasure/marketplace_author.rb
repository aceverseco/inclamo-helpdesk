# frozen_string_literal: true

module Inclamo
  module Erasure
    # A buyer who asked a public question or wrote a review on a marketplace and
    # asks for the helpdesk's copy to be deleted (capability
    # rozetka-questions-and-reviews). Nothing here ties them to a contact, so they
    # are found in their shop by the name they wrote under; the operator chooses
    # among namesakes by the entry.
    #
    # What stays is an empty mark of each text: it is still on the platform, and
    # without the mark the next reading would bring it back.
    class MarketplaceAuthor
      # Of one entry: its row, and what the author wrote in it.
      Found = Data.define(:entry, :texts)

      # The shops something public was read of.
      def self.shops
        Inclamo::MarketplaceConnection.where(id: Inclamo::MarketplaceThread.public_entries.select(:connection_id)).order(:account_id, :id).to_a
      end

      def initialize(connection, name:, entry: nil)
        @connection = connection
        @name = name.to_s.squish.downcase
        @entry = entry
      end

      # The latest entry first.
      def find
        texts = theirs.includes(:thread).order(:written_at, :id).group_by(&:thread)
        texts.map { |entry, written| Found.new(entry: entry, texts: written) }.sort_by { |one| [-one.texts.last.written_at.to_f, one.entry.id] }
      end

      # How many entries that were. The shop's row is held, so no reading writes
      # any of it back meanwhile.
      def erase
        @connection.with_lock do
          entries = theirs.distinct.pluck(:thread_id)
          empty(theirs)
          # What the shop said is about them where nobody else has written.
          left = texts.of_buyers.kept.where(thread_id: entries).select(:thread_id)
          empty(texts.where(thread_id: entries).where.not(thread_id: left))
          entries.size
        end
      end

      private

      def texts
        Inclamo::MarketplacePublicText.where(thread_id: @connection.threads.public_entries.select(:id))
      end

      def theirs
        found = texts.of_buyers.kept.where('lower(author_name) = ?', @name)
        @entry ? found.where(thread_id: @entry) : found
      end

      def empty(rows)
        now = Time.current
        rows.update_all(erased_at: now, author_name: nil, text: nil, details: {}, reason: nil, updated_at: now) # rubocop:disable Rails/SkipsModelValidations
      end
    end
  end
end
