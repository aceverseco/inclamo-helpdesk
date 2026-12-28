# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # Knows the parts of our replies again among the messages a platform shows
      # (capability marketplace-replies), whoever read them: the reading of the
      # shop, the look for a reply whose fate is open, the look before a reply of
      # the AI agent. So a reply is never filed as an answer somebody gave
      # outside the helpdesk, and never sent again while it is there.
      #
      # A part is known by the platform's id. Where that is not known, or the
      # dialog shows another, it is known by its fingerprint and by the time it
      # was sent at. Each message is one part and no other: of two equal replies
      # one that the platform holds once has arrived once.
      class OwnReplies
        # How far the platform's clock may be behind ours.
        CLOCKS = 60.seconds
        # A platform that does not answer may still take what it was given. One
        # that answered has it already.
        LATE = 10.minutes
        ANSWERED = 2.minutes
        # A request that began so lately may still get its answer.
        IN_FLIGHT = 30.seconds

        def initialize(thread, adapter_class)
          @thread = thread
          @adapter = adapter_class
        end

        # `messages` are all that were read, the oldest first: of a part whose
        # own message is among them nothing else is taken for it.
        def read_back!(messages)
          return unless own.exists?

          Outcome.locking(@thread) do
            known = own.where(external_id: messages.map(&:external_id)).index_by(&:external_id)
            told = messages.filter_map { |one| learn(known[one.external_id], one) if known[one.external_id] }
            told += claim(unknown(messages), known.keys)
            told.uniq.each { |message_id| Outcome.new(@thread, message_id, @adapter).known! }
          end
        end

        # Whether one of them may be a reply that is on its way at this moment, in
        # other words than it was sent: the answer will name it.
        def on_its_way?(messages)
          began = own.uncertain.where(created_at: IN_FLIGHT.ago..).minimum(:created_at)
          began.present? && unknown(messages).any? { |one| one.written_at >= began - CLOCKS }
        end

        # Whether a part of `keys` may be among them though it was not known again:
        # the shop's side wrote something at its time that is no other reply of
        # ours and was not here before. Platforms change texts and pictures.
        def hidden_among?(messages, keys)
          open = own.uncertain.where(id: keys.map(&:id)).to_a
          return false if open.empty?

          here = @thread.message_keys.where(external_id: messages.map(&:external_id)).index_by(&:external_id)
          messages.any? { |one| open.any? { |part| may_be?(part, one, here[one.external_id]) } }
        end

        private

        def own
          @thread.message_keys.where(kind: %w[pending sent])
        end

        # `key` is that of the message, where it has one.
        def may_be?(part, message, key)
          return false if key&.sent? || message.written_at.nil? || !shops?(message)

          window(part).cover?(message.written_at) && (key.nil? || key.created_at > part.created_at)
        end

        def unknown(messages)
          here = @thread.message_keys.where(external_id: messages.map(&:external_id)).pluck(:external_id).to_set
          messages.uniq(&:external_id).select { |one| here.exclude?(one.external_id) && !one.unreadable && one.written_at && shops?(one) }
        end

        # Where the platform does not say who wrote, anybody may be the shop.
        def shops?(message)
          !@adapter.author_roles? || %i[shop automatic].include?(message.author)
        end

        # Answers the reply it is a part of when something new is known of it.
        def learn(key, message)
          key.update!(checks: Inclamo::MarketplaceMessageKey::SHOWN) if key.checks.zero? && !key.waiting?
          said = message.delivery&.to_s
          return if said.nil? || said == key.delivery || (said == 'waiting' && key.delivery)

          key.update!(Parts.verdict(@adapter, said, message.reason))
          key.chatwoot_message_id
        end

        def claim(messages, shown)
          return [] if messages.empty?

          open = candidates(messages, shown)
          reader = Marketplaces.adapter(@thread.connection, purpose: :reply)
          messages.filter_map do |one|
            print = reader.fingerprint(one) || next
            key = open.find { |candidate| candidate.fingerprint == print && window(candidate).cover?(one.written_at) } || next
            open.delete(key)
            said = key.waiting? && one.delivery.nil? ? {} : Parts.verdict(@adapter, one.delivery, one.reason)
            known = key.pending? ? Inclamo::MarketplaceMessageKey::GUESSED : Inclamo::MarketplaceMessageKey::SHOWN
            key.update!(kind: 'sent', external_id: one.external_id, checks: known, **said)
            key.chatwoot_message_id
          end
        end

        # What the platform said it took comes before what it may have taken. One
        # whose id was shown before is that message.
        def candidates(messages, shown)
          sent = own.sent.where(created_at: (messages.map(&:written_at).min - ANSWERED)..).order(:id)
          sent.select { |key| key.external_id.nil? || (key.checks.zero? && shown.exclude?(key.external_id)) } + own.uncertain.order(:id).to_a
        end

        def window(key)
          (key.created_at - CLOCKS)..(key.created_at + (key.sent? ? ANSWERED : LATE))
        end
      end
    end
  end
end
