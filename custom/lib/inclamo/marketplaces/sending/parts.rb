# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # The parts of one reply with their keys (Inclamo::MarketplaceMessageKey),
      # while they leave. All of them are written down before the first leaves,
      # and each once more right before its request: whoever finds them after a
      # process that was killed can tell what has left, what may have, and what
      # has not. Until somebody has the answer, `check_at` says when Settle looks.
      class Parts
        class << self
          # How long to wait before look number `looks` at a reply (0 is the
          # first) after the one before it, or nil when that was the last.
          def wait(adapter_class, state, looks)
            times = [0, *adapter_class.settle_after(state)]
            Pace.own(times[looks + 1] - times[looks]).seconds if times[looks + 1]
          end

          # What a part's key gets from what the platform said of it: `state` is
          # that of a Delivery or of a RemoteMessage.
          def verdict(adapter_class, state, reason)
            case state&.to_sym
            when :waiting then { delivery: 'waiting', reason: nil, checks: 0, check_at: Time.current + wait(adapter_class, :waiting, 0) }
            when :passed then { delivery: 'passed', reason: nil, check_at: nil }
            when :blocked then { delivery: 'blocked', reason: kept(reason), check_at: nil }
            else { check_at: nil }
            end
          end

          # A reason in the platform's own words, or a symbol for one of ours.
          def reason_of(key)
            key.reason&.match?(SYMBOL) ? key.reason.delete_prefix(':').to_sym : key.reason
          end

          private

          def kept(reason)
            reason.is_a?(Symbol) ? ":#{reason}" : reason.to_s.squish.first(MAX_REASON).presence
          end
        end

        SYMBOL = /\A:[a-z_]+\z/
        MAX_REASON = 255

        def initialize(thread, message_id, adapter_class)
          @thread = thread
          @message_id = message_id
          @adapter = adapter_class
        end

        # The first part first, as they are now.
        def keys
          Inclamo::MarketplaceMessageKey.parts_of(@message_id).to_a
        end

        # Whether Settle has still to find out about an earlier try.
        def looked_for?
          of_message.uncertain.where.not(check_at: nil).exists?
        end

        def uncertain
          of_message.uncertain.to_a
        end

        # A key for each unit that has none. Units are known by their place: where
        # the reply was cut otherwise before (the platform's rules have changed
        # since), nobody can tell what is missing.
        def lay_out!(units)
          prints = fingerprints(units)
          known = keys
          raise NotSent.new(:cut_otherwise, platform: @adapter.title) unless known.empty? || same_cut?(known, prints)

          now = Time.current
          rows = units.each_index.map do |index|
            { thread_id: @thread.id, chatwoot_message_id: @message_id, part: units.size - index, kind: 'pending', fingerprint: prints[index],
              created_at: now, updated_at: now }
          end
          transaction do
            Inclamo::MarketplaceMessageKey.insert_all(rows) # rubocop:disable Rails/SkipsModelValidations
            look_after!(first_wait)
          end
        end

        # [[key, unit]] of what has not arrived.
        def left(units)
          keys.select(&:pending?).map { |key| [key, units[units.size - key.part]] }
        end

        # To be there before the request is made. False when another worker was
        # at this part since the key was read: then this one leaves it alone.
        # rubocop:disable Rails/SkipsModelValidations
        def begin!(key)
          transaction do
            look_after!(first_wait)
            now = Time.current
            of_message.pending.where(id: key.id, attempts: key.attempts)
                      .update_all(attempts: key.attempts + 1, checks: 0, created_at: now, updated_at: now) == 1
          end
        end

        # The request came to nothing. False when the part has arrived all the
        # same, and was read back meanwhile.
        def never_left!(key)
          of_message.pending.where(id: key.id).update_all(attempts: 0, updated_at: Time.current) == 1
        end
        # rubocop:enable Rails/SkipsModelValidations

        # The platform has the part. It may have been read back before the answer
        # came: what was read is the later word.
        def arrived!(key, delivery)
          learn_author!(key, delivery)
          Outcome.locking(@thread) do
            key.reload
            name = delivery.external_id.to_s.presence
            take_back(name) if name && key.external_id.nil?
            said = key.sent? && key.delivery ? {} : self.class.verdict(@adapter, delivery.state, delivery.reason)
            known = name && key.external_id == name ? Inclamo::MarketplaceMessageKey::SHOWN : key.known_by
            key.update!(kind: 'sent', external_id: key.external_id || unused(name), known_by: known, **said)
            outcome.known!
          end
        end

        # The reply comes again before long: until then there is nothing Settle
        # could find out. What of it has not left is laid out anew.
        def come_later!
          transaction do
            of_message.laid_out.delete_all
            of_message.pending.update_all(check_at: nil) # rubocop:disable Rails/SkipsModelValidations
          end
        end

        # Nobody knows whether the platform has it: Settle looks, counted from now.
        def in_doubt!
          transaction { look_after!(first_wait) }
        end

        def outcome
          Outcome.new(@thread, @message_id, @adapter)
        end

        private

        def of_message
          Inclamo::MarketplaceMessageKey.of_reply(@message_id)
        end

        def transaction(&)
          Inclamo::MarketplaceMessageKey.transaction(requires_new: true, &)
        end

        def first_wait
          self.class.wait(@adapter, :unknown, 0)
        end

        def look_after!(wait)
          of_message.pending.update_all(check_at: Time.current + wait) # rubocop:disable Rails/SkipsModelValidations
        end

        def fingerprints(units)
          adapter = Marketplaces.adapter(@thread.connection, purpose: :reply)
          units.map { |unit| adapter.fingerprint(unit) }
        end

        def same_cut?(known, prints)
          known.first.part == prints.size && known.all? { |key| key.fingerprint == prints[prints.size - key.part] }
        end

        # By the time the part left: another key of the shop may have been entered
        # since. Not in the dialog's lock, as the shop's row is never locked behind it.
        def learn_author!(key, delivery)
          Authors.new(@thread.connection).learn!(delivery, key.reload.created_at)
        end

        # A reading during the request took this message for an earlier part of the
        # same words that nobody had answered for. The platform knows better, and
        # that part is looked for again.
        def take_back(name)
          other = @thread.message_keys.sent.find_by(external_id: name, known_by: Inclamo::MarketplaceMessageKey::GUESSED) || return
          other.update!(kind: 'pending', external_id: nil, known_by: nil, delivery: nil, reason: nil, checks: 0, check_at: Time.current + first_wait)
          Outcome.new(@thread, other.chatwoot_message_id, @adapter).open_again!
        end

        # Two messages the platform gives one name are a name we do not know. One
        # that a reading during the request could not file yet is this one.
        def unused(name)
          return if name.nil?

          @thread.message_keys.tried.where(external_id: name).delete_all
          name unless @thread.message_keys.exists?(external_id: name)
        end
      end
    end
  end
end
