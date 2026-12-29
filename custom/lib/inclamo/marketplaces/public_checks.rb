# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds out what became of the answers to a public question or review (capability
    # rozetka-questions-and-reviews): one the platform is still looking at, and one it
    # said nothing of. Each look asks for the entry alone, and is counted in the
    # Budget as reading is. It never sends anything.
    #
    # The ordinary reading of the list says the same things, only later, and goes on
    # after the last look.
    class PublicChecks
      # From one look to the next: they come 1, 5, 20 and 75 minutes after the answer
      # left, and then 3, 12, 24 and 72 hours.
      WAITS = [1.minute, 4.minutes, 15.minutes, 55.minutes, 105.minutes, 9.hours, 12.hours, 48.hours].map(&:to_i).freeze
      # After so many looks an answer the list does not have is not coming: Rozetka
      # renews its reviews once an hour.
      SURE = 4
      # A look a little early is no look too many.
      EARLY = 1.second
      # The dispatcher makes up for a job that is lost; one that is only late gets
      # this long.
      LATE = 20.seconds
      # After a look that failed.
      AGAIN = 5.minutes.to_i

      class << self
        # Nil after the last one.
        def next_look_at(looks)
          Time.current + Pace.own(WAITS[looks]) if WAITS[looks]
        end

        def later(entry)
          at = entry.public_texts.minimum(:check_at)
          PublicCheckJob.set(wait_until: at).perform_later(entry.id) if at
        end

        # Queues the looks that did not take place, of shops that may be asked.
        def dispatch
          platforms = Marketplaces.public_platforms
          return if platforms.empty?

          late = Inclamo::MarketplacePublicText.where(check_at: ..LATE.ago)
          shops = Inclamo::MarketplaceConnection.readable.where(platform: platforms)
          Inclamo::MarketplaceThread.where(id: late.select(:thread_id), connection_id: shops.select(:id)).pluck(:id)
                                    .each { |id| PublicCheckJob.perform_later(id) }
        end

        def call(entry_id)
          entry = Inclamo::MarketplaceThread.public_entries.find_by(id: entry_id)
          new(entry).call if entry&.connection && Marketplaces.public_texts?(entry.connection.platform)
        end
      end

      def initialize(entry)
        @entry = entry
        @connection = entry.connection
      end

      def call
        due = @entry.public_texts.where(check_at: ..EARLY.from_now).pluck(:id, :checks).to_h
        return if due.empty? || !Inclamo::MarketplaceConnection.readable.exists?(id: @connection.id)

        shown = Marketplaces.with_fresh_token(@connection, purpose: :poll) { |adapter| adapter.public_entry(@entry.external_id) }
        decide(due, shown)
        self.class.later(@entry)
      rescue Error => e
        put_off(due, e)
      end

      private

      # Somebody else may have looked in the same moment: a look counts once.
      def decide(due, shown)
        @connection.while_connected do
          texts = @entry.public_texts.where(id: due.keys).select { |text| text.check_at && text.checks == due[text.id] }
          texts.each { |text| text.update!(checks: text.checks + 1, check_at: self.class.next_look_at(text.checks + 1)) }
          shown ? PublicIntake.new(@connection).take(shown) : texts.select(&:in_review?).each(&:missed!)
          texts.each { |text| conclude(text.reload, shown) }
        end
      end

      # Whether an answer nobody confirmed has arrived: the entry was shown without it.
      def conclude(text, shown)
        return unless text.unconfirmed?
        return text.update!(state: 'unknown') if text.checks < SURE

        reason = shown ? Inclamo::MarketplacePublicText::NOT_ARRIVED : Inclamo::MarketplacePublicText::GONE
        text.update!(state: 'refused', reason: reason, check_at: nil)
      end

      # It was no look. Only a refusal of the key itself says something of the shop.
      def put_off(due, error)
        Rails.logger.warn("[inclamo] #{@connection.platform} did not show public text #{@entry.id}: #{error.class.name}: #{error.message}")
        @connection.refuse! if error.is_a?(Error::Unauthorized)
        # rubocop:disable Rails/SkipsModelValidations
        @entry.public_texts.where(id: due.keys).where.not(check_at: nil).update_all(check_at: again_at(error))
        # rubocop:enable Rails/SkipsModelValidations
        self.class.later(@entry)
      end

      def again_at(error)
        case error
        when Error::Throttled then Pace.after_throttled(error)
        when Error::Forbidden then Pace.after_missing_right
        else Time.current + Pace.own(AGAIN)
        end
      end
    end
  end
end
