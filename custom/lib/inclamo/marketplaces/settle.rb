# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds out what became of the replies of one dialog that left without an
    # answer, or that the platform has not decided about (capability
    # marketplace-replies). It reads the dialog a few times, further and further
    # apart (Adapter.settle_after), and then says so either way. It never sends
    # anything: what did not arrive is shown as failed, and a person sends it
    # again. A reply whose process was killed ends here too, whether it had
    # begun to leave or not (Sending::Promise).
    class Settle
      # A look a little early is no look too many.
      EARLY = 1.second
      # The dispatcher makes up for a job that is lost, or that found the dialog
      # in somebody's turn; one that is only late gets this long.
      LATE = 20.seconds

      class << self
        def call(thread_id)
          thread = Inclamo::MarketplaceThread.find_by(id: thread_id) || return
          adapter = Marketplaces.adapter_class(thread.connection.platform) || return
          return if due(thread.message_keys).none?

          # Whoever has the turn may be sending the very reply.
          later(thread) if Sending::Turn.take(thread_id) { new(thread, adapter).call }
        end

        # The next look at what is still open in a dialog, where something is. A
        # promise that is not kept is the dispatcher's to find.
        def later(thread)
          at = thread.message_keys.where.not(kind: 'promised').minimum(:check_at)
          SettleJob.set(wait_until: at).perform_later(thread.id) if at
        end

        # Queues the looks that did not take place.
        def dispatch
          late = to_look_at(Inclamo::MarketplaceMessageKey.where(check_at: ..LATE.ago))
          known = Inclamo::MarketplaceConnection.where(platform: ADAPTERS.keys)
          threads = Inclamo::MarketplaceThread.where(id: late.select(:thread_id), connection_id: known.select(:id))
          threads.pluck(:id).each { |id| SettleJob.perform_later(id) }
        end

        def due(keys)
          to_look_at(keys.where(check_at: ..EARLY.from_now))
        end

        private

        # Not the replies whose job is still to come.
        def to_look_at(keys)
          coming = Sending::Promise.still_to_come(keys.promised.pluck(:chatwoot_message_id))
          keys.where.not(kind: 'promised').or(keys.where.not(chatwoot_message_id: coming))
        end
      end

      def initialize(thread, adapter_class)
        @thread = thread
        @adapter = adapter_class
      end

      def call
        promised, due = self.class.due(@thread.message_keys).order(:id).partition(&:promised?)
        promised.each { |key| outcome(key.chatwoot_message_id).given_up! }
        asked = due.select { |key| key.uncertain? || key.waiting? }
        showed_all = look(asked) if asked.any?
        due.map(&:chatwoot_message_id).uniq.each { |message_id| decide(message_id, asked, showed_all) }
      end

      private

      # Whether the platform showed all there is in the dialog.
      def look(keys)
        Sending::Look.new(@thread, @adapter).for_parts(keys)
      rescue NotSent, Error => e
        Rails.logger.warn("[inclamo] #{@adapter.key} did not show dialog #{@thread.id} for the sake of a reply: #{e.class.name}: #{e.message}")
        false
      end

      # The parts of one reply after the look. Some of them may have begun to
      # leave since: nobody decides about what he did not look for.
      def decide(message_id, asked, showed_all)
        keys = Inclamo::MarketplaceMessageKey.parts_of(message_id).to_a
        unsure = keys.select(&:uncertain?)
        return if (unsure - asked).any?

        if unsure.any? then wait_or(unsure, :unknown) { fail!(message_id, showed_all ? :not_arrived : :unknown) }
        elsif keys.any?(&:pending?) then fail!(message_id)
        end
        (keys & asked).select(&:waiting?).each { |key| wait_or([key], :waiting) { without_verdict!(key) } }
      end

      # The message stays "sent". Should the verdict come with a later reading,
      # it still counts.
      def without_verdict!(key)
        key.update!(check_at: nil)
        what = "message #{key.chatwoot_message_id} in dialog #{@thread.id}"
        Rails.logger.info("[inclamo] #{@adapter.key} has not decided about #{what}: not asked again")
      end

      # Another look, or what the block does after the last.
      def wait_or(keys, state)
        looks = keys.first.checks + 1
        wait = Sending::Parts.wait(@adapter, state, looks)
        return yield unless wait

        rows = Inclamo::MarketplaceMessageKey.where(id: keys)
        rows.update_all(checks: looks) # rubocop:disable Rails/SkipsModelValidations
        rows = Inclamo::MarketplaceMessageKey.pending.of_reply(keys.first.chatwoot_message_id) if state == :unknown
        rows.update_all(check_at: wait.from_now) # rubocop:disable Rails/SkipsModelValidations
      end

      # Without a code: what of it left has arrived, and the rest never left.
      def fail!(message_id, code = nil)
        reason = NotSent.new(code, platform: @adapter.title) if code
        outcome(message_id).failed!(reason)
      end

      def outcome(message_id)
        Sending::Outcome.new(@thread, message_id, @adapter)
      end
    end
  end
end
