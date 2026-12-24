# frozen_string_literal: true

module Inclamo
  module Meta
    # The listings of several sources as one, newest first. The next
    # publication is known only once every listing has shown its own next one,
    # so the walk stops when a listing needs another page and no call is left.
    class Merge
      # The time of the last publication looked at.
      attr_reader :reached
      # The names of the publications taken by this answer, and of those taken
      # before it as far as they are known: the ones on the pages in hand, and
      # the ones the caller named.
      attr_reader :seen

      # `positions`: the cursor's, or nil to start from the newest; `seen`: the
      # names of publications that earlier answers took.
      def initialize(sources, positions, reader, seen: [])
        listings = sources.flat_map { |source| Listing.of(source) }
        @feeds = positions ? resume(listings, positions) : listings.map { |listing| Feed.new(listing) }
        @reader = reader
        @seen = seen.to_set
        @interrupted = false
      end

      # Yields each publication once. The caller breaks off when it has enough.
      def each
        @walked = @reader.open(@feeds)
        @seen.merge(@feeds.flat_map(&:taken).flat_map(&:names))
        while (feed = next_feed)
          publication = take(feed)
          yield publication if publication
        end
      end

      # Whether the calls ended before the listings did.
      def interrupted?
        @interrupted
      end

      # The positions for the next answer; empty when there is nothing more.
      # Listings this answer did not get to come first, so that among many
      # none is left out for good.
      def positions
        @feeds.reject(&:over?).partition(&:unread?).flatten.to_h { |feed| [feed.listing.key, feed.position] }
      end

      # { source id => { listing kind => status } } of the listings read by this answer.
      def statuses
        @feeds.select(&:status).group_by { |feed| feed.listing.source.id }
              .transform_values { |feeds| feeds.to_h { |feed| [feed.listing.kind, feed.status] } }
      end

      private

      # A listing the cursor does not name was read to its end; one it names
      # and the member no longer sees is not looked at. The order is the cursor's.
      def resume(listings, positions)
        known = listings.index_by(&:key)
        positions.filter_map { |key, (after, last)| Feed.new(known[key], after: after, last: last) if known.key?(key) }
      end

      def next_feed
        unless @walked.all? { |feed| fill(feed) }
          @interrupted = true
          return
        end
        feed = @walked.select(&:head).max_by { |one| one.head.place }
        @interrupted = feed.nil? && @walked.size < @feeds.size
        feed
      end

      # Pages may be empty: reads on until there is a publication or an end.
      def fill(feed)
        while feed.hungry?
          return false unless @reader.read(feed)
        end
        true
      end

      # The feed's next publication, or nil when it was seen already. A Reel
      # that is among the posts too is taken from both at once.
      def take(feed)
        found = feed.take
        @reached = found.published_at
        return if found.names.any? { |name| @seen.include?(name) }

        twin = beside(feed)&.upcoming(found)
        @seen.merge(found.names, twin ? twin.names : [])
        twin ? found.joined_with(twin) : found
      end

      # The other listing of the same source, when it has one.
      def beside(feed)
        @walked.find { |one| one != feed && one.listing.source.id == feed.listing.source.id }
      end
    end
  end
end
