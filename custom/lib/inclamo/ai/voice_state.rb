# frozen_string_literal: true

module Inclamo
  module Ai
    # Whether the AI service can take voice calls of the account's websites now
    # (capability widget-voice-availability; docs/ai-connector.md §5.9):
    # available, off until a moment, or off until it says otherwise. The state
    # is kept on the account's connection, so it holds for every inbox of the
    # account and a new connection starts without it (Connect);
    # AiConnection#voice_available? reads it.
    #
    # It changes in two ways. The AI service says it (`tell`). Or it refuses a
    # visitor's press (`refused_press`), which counts for at most an hour and
    # never replaces what the AI service said while that press was under way.
    # Each change leaves one line in the log.
    class VoiceState
      REASON_FORMAT = /\A[a-z0-9_]{1,50}\z/
      # Kept for a reason that is not a short code, or is missing.
      OTHER_REASON = 'other'
      # Kept for a refusal at the press. The AI service's own code is in the
      # log only: the moment kept with it is not the one the code is about.
      REFUSED_REASON = 'refused'
      REFUSAL_LASTS = 1.hour

      attr_reader :back_at, :reason

      # The state a message of the AI service names, or nil when it does not
      # read. A moment that has passed means that voice is available.
      def self.read(body)
        return unless body['contract'] == CONTRACT
        return new(off: false) if body['available'] == true
        return unless body['available'] == false

        back_at = time(body['until'])
        return if back_at.nil? && !body['until'].nil?
        return new(off: false) if back_at && back_at <= Time.current

        new(off: true, back_at: back_at, reason: reason_code(body['reason']))
      end

      # A moment with its zone, or nil when there is none that reads.
      def self.time(value)
        return unless value.is_a?(String) && Calls::TIME_FORMAT.match?(value)

        parsed = Time.iso8601(value)
        parsed if Calls::YEARS.cover?(parsed.year)
      rescue ArgumentError
        nil
      end

      def self.reason_code(value)
        value.is_a?(String) && REASON_FORMAT.match?(value) ? value : OTHER_REASON
      end

      # Keeps what the AI service said with the token of `bot`. Said again, it
      # changes nothing. Raises NotConnected when the connection is not that
      # bot's any more.
      def self.tell(account, bot, state)
        changed = Inclamo::AiConnection.transaction do
          record = Inclamo::AiConnection.active.lock.find_by(account_id: account.id, agent_bot_id: bot.id)
          raise Error::NotConnected, 'the account is not connected' unless record

          record.assign_attributes(state.columns)
          record.changed? && record.save!(validate: false)
        end
        log(account.id, state.to_s) if changed
      end

      # The AI service refused a press with "not now" (Error::VoiceNotNow): voice
      # is off until the moment the refusal names, or without one for an hour,
      # and never for longer than that. `record` is the connection as it was
      # read before the AI service was asked. The one conditional update writes
      # over that state only: a message that came in between stays as it is, and
      # of two presses at once the first refusal is kept.
      def self.refused_press(record, refusal)
        now = Time.current
        back_at = [refusal.available_at, now + REFUSAL_LASTS].compact.min
        return if back_at <= now

        state = new(off: true, back_at: back_at, reason: REFUSED_REASON)
        found = Inclamo::AiConnection.active.where(id: record.id, agent_bot_id: record.agent_bot_id).where(record.voice_columns)
        changed = found.update_all(state.columns.merge(updated_at: now)) # rubocop:disable Rails/SkipsModelValidations
        log(record.account_id, "#{state} (#{refusal.reason})") if changed.positive?
      end

      def self.log(account_id, words)
        Rails.logger.info("[inclamo] voice of account #{account_id} is #{words}")
      end
      private_class_method :log

      def initialize(off:, back_at: nil, reason: nil)
        @off = off
        @back_at = back_at
        @reason = reason
      end

      def off?
        @off
      end

      # As the connection's row keeps it.
      def columns
        { voice_off: off?, voice_off_until: back_at, voice_off_reason: reason }
      end

      # As the call of §5.9 answers it.
      def to_h
        off? ? { available: false, until: back_at&.utc&.iso8601, reason: reason } : { available: true }
      end

      # For the log.
      def to_s
        return 'on' unless off?

        "off until #{back_at ? back_at.utc.iso8601 : 'the AI service says otherwise'}: #{reason}"
      end
    end
  end
end
