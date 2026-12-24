# frozen_string_literal: true

module Inclamo
  module Meta
    # How far one listing has been read: the page in hand, what was taken from
    # it and what is left. It starts from where an earlier answer stopped
    # (`after`, the page's cursor, and `last`, the place of the last
    # publication taken) and says where the next answer should go on.
    class Feed
      attr_reader :listing, :after, :taken, :status

      def initialize(listing, after: nil, last: nil)
        @listing = listing
        @after = after
        @last = last
        put_down
      end

      # Meta's page for `after`. A page asked for again may have changed: what
      # was taken is known by its place, not by its position.
      def receive(page)
        listed = listing.publications(page.items).sort_by(&:place).reverse
        @taken, @rest = listed.partition { |one| @last && (one.place <=> @last) >= 0 }
        # A page that names itself as the next one would be read for ever.
        @following = page.after unless page.after == @after
        @in_hand = true
        @status = 'ok'
      end

      # A listing that may answer later stays where it is for the next answer;
      # one that needs a person is over until the gallery is opened again.
      def fail(error)
        @status = error.status
        @paused = error.transient?
        @over = !@paused
      end

      def head
        @rest.first
      end

      def take
        @rest.shift.tap do |one|
          @taken << one
          @last = one.place
        end
      end

      # The same publication among those of the page still to be taken.
      def upcoming(publication)
        names = publication.names
        @rest.find { |one| one.names.intersect?(names) }
      end

      # Whether Meta must be asked before this listing's next publication is known.
      def hungry?
        !@paused && !over? && @rest.empty?
      end

      # Leaves a used up page for the next one.
      def turn
        return unless @in_hand

        @after = @following
        @last = nil
        put_down
      end

      def over?
        @over || (@in_hand && @rest.empty? && @following.nil?)
      end

      def unread?
        !@in_hand && !@paused && !@over
      end

      # [after, last] for the cursor of the next answer.
      def position
        @in_hand && @rest.empty? ? [@following, nil] : [@after, @last]
      end

      private

      def put_down
        @in_hand = false
        @rest = []
        @taken = []
        @following = nil
      end
    end
  end
end
