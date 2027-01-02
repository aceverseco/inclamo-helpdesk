# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # Carries the parts of one reply to its dialog, in their order, one request
      # each. The caller has the dialog's turn.
      #
      # After a request nobody answered it goes no further, and Settle finds out.
      # A reply does not wait here for a better moment either: somebody may write
      # something else meanwhile. It fails with the reason, and a person decides.
      # Only where we hold a call back ourselves, for less than a minute, does the
      # reply come again (SendService): what is raised then is MethodOverBudget.
      class Courier
        def initialize(message, thread, adapter_class, turn)
          @message = message
          @thread = thread
          @adapter = adapter_class
          @turn = turn
          @parts = Parts.new(thread, message.id, adapter_class)
        end

        def call
          return if @parts.looked_for?

          units = plan
          @parts.lay_out!(units)
          look if @parts.left(units).any?
          while (key, unit = @parts.left(units).first)
            return unless wanted? && deliver(key, unit)
          end
          @parts.outcome.known!
        rescue ActiveRecord::RecordNotFound
          raise
        rescue Error::MethodOverBudget
          @parts.come_later!
          raise
        rescue StandardError => e
          report(e) unless e.is_a?(NotSent)
          # Of a part that may have left, Settle finds out what we did not.
          @parts.outcome.failed!(NotSent.for(e, @adapter)) if ours?(e) || !@parts.looked_for?
        end

        private

        # A unit for each request. An adapter's plan asks the platform nothing.
        def plan
          reply = Outgoing.prepare(@message, @adapter)
          Marketplaces.adapter(@thread.connection, purpose: :reply).plan(reply).presence || raise(NotSent.new(:empty, platform: @adapter.title))
        end

        # A person's reply is looked for only when a part of it may be there
        # already. It leaves again when the platform showed all it has.
        def look
          unsure = @parts.uncertain
          from_ai = Outgoing.author(@message) == :ai
          return if unsure.empty? && !from_ai

          @turn.go_on!
          look = Look.new(@thread, @adapter)
          return look.before_reply_of_ai(@message, unsure) if from_ai

          raise NotSent.new(:unknown, platform: @adapter.title) unless settled?(look, unsure)
        end

        # Whoever read the dialog meanwhile may have found them. Where nobody did,
        # what kept us from looking is the reason.
        def settled?(look, keys)
          look.for_parts(keys) || @parts.uncertain.empty?
        rescue NotSent, Error => e
          raise if @parts.uncertain.any?

          report(e)
          true
        end

        # Somebody may have deleted the reply, or the whole conversation, since
        # the part before left.
        def wanted?
          now = Message.find_by(id: @message.id)
          gone = now.nil? || now.deleted || now.conversation.nil?
          @parts.outcome.failed! if gone
          !gone && !now.failed?
        end

        # Whether the next part may leave.
        def deliver(key, unit)
          @turn.go_on!
          return false unless @parts.begin!(key)

          delivery = Shop.new(@thread.connection_id, @adapter, @thread.site).ask { |adapter| adapter.deliver(@thread, unit) }
          @parts.arrived!(key, delivery)
          # The answer may have put an earlier part in doubt again.
          !@parts.looked_for?
        rescue StandardError => e
          raise if came_to_nothing?(e) && @parts.never_left!(key)

          report(e)
          # Read back already, by whoever read the dialog meanwhile.
          return true if key.reload.sent?

          @parts.in_doubt!
          false
        end

        def came_to_nothing?(error)
          ours?(error) && !(error.is_a?(Error) && error.outcome_unknown?)
        end

        def ours?(error)
          error.is_a?(Error) || error.is_a?(NotSent)
        end

        # Never the words of an error that is not ours: they may quote the reply.
        def report(error)
          words = ours?(error) ? "#{error.class.name}: #{error.message}" : "#{error.class.name} at #{error.backtrace&.first}"
          Rails.logger.warn("[inclamo] #{@adapter.key} did not take message #{@message.id} at once, dialog #{@thread.id}: #{words}")
        end
      end
    end
  end
end
