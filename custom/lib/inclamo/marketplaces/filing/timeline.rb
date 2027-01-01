# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # Puts the messages of a dialog in the platform's order and gives each the
      # time it is shown at. That is the platform's own time, except where it
      # would lose the order or make no sense:
      #
      # - platforms count in seconds, and Chatwoot shows two messages of one
      #   moment in any order, so the later of them goes a millisecond on;
      # - no message is of the future, or of no time at all: it is of now.
      #
      # One filed before keeps its time, and the others go around it.
      class Timeline
        GAP = Rational(1, 1000)

        # `keys` are the dialog's keys by the platform's id.
        def initialize(messages, keys, now)
          @messages = messages.uniq(&:external_id)
          @keys = keys
          @now = now
          filed = keys.values.select(&:received?).filter_map(&:chatwoot_message_id)
          @times = Message.unscoped.where(id: filed).pluck(:id, :created_at).to_h
        end

        # [Entry], the oldest first.
        def entries
          ordered = @messages.each_with_index.sort_by { |message, index| [time_of(message), index] }.map(&:first)
          next_shown = next_shown(ordered)
          earlier = nil
          ordered.each_with_index.map do |message, index|
            earlier = shown(message) || between(time_of(message), earlier, next_shown[index])
            Entry.new(message, @keys[message.external_id], earlier)
          end
        end

        private

        # When it is shown here already, or nil.
        def shown(message)
          @times[@keys[message.external_id]&.chatwoot_message_id]
        end

        def time_of(message)
          written_at = message.written_at
          return shown(message) || @now unless written_at&.to_i&.positive?

          [written_at, @now].min
        end

        # For each place, the time of the next message that is shown already.
        def next_shown(ordered)
          following = nil
          ordered.reverse.map { |message| following.tap { following = shown(message) || following } }.reverse
        end

        def between(time, earlier, later)
          time = earlier + GAP if earlier && time <= earlier
          return time if later.nil? || time < later

          earlier && earlier < later ? earlier + ((later - earlier) / 2) : later - GAP
        end
      end
    end
  end
end
