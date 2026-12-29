# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Gives a person's answer to a public question or review (capability
    # rozetka-questions-and-reviews). Everybody reads it and it cannot be taken back,
    # so it is looked at closely before it leaves, and it leaves once:
    #
    # - The platform shows the entry anew first. What was written there since the
    #   page was opened, in its cabinet too, is for the person to see before.
    # - The answer is written down before the platform is asked to take it. The same
    #   press of the button is known by its name, and an answer the platform said
    #   nothing of is looked for (PublicChecks), and not sent again before it is known
    #   not to be there.
    #
    # Nothing here goes through Chatwoot's messages: no variable is filled in, no
    # signature, greeting or survey follows.
    class PublicAnswers
      # Why nothing left, as a code; `facts` go into its sentence.
      class Refused < StandardError
        attr_reader :code, :facts

        def initialize(code, facts = {})
          super(code.to_s)
          @code = code
          @facts = facts
        end
      end

      STATES = { accepted: 'published', waiting: 'in_review', blocked: 'blocked' }.freeze

      def initialize(entry, user:)
        @entry = entry
        @connection = entry.connection
        @platform = Marketplaces.adapter_class(@connection.platform)
        @user = user
      end

      # `operation_id` names one press of the button, however often it arrives;
      # `seen` is what the person was shown of the entry (PublicPresenter.seen).
      def give(text, operation_id:, seen:)
        return if pressed_before?(operation_id)

        words = publishable(text)
        answer = write_down(look, words, operation_id, seen)
        send_out(answer) if answer
      end

      private

      # And carried out: of a refused answer nothing is there. When that did not
      # reach the person, the same press comes again, and is no success.
      def pressed_before?(operation_id)
        @entry.public_texts.where.not(state: 'refused').exists?(operation_id: operation_id)
      end

      def publishable(text)
        # No database takes this character, and nobody sees it.
        words = text.to_s.delete("\u0000").gsub("\r\n", "\n").strip
        code, fragment = PublicRules.problem(words, @platform.rules)
        refuse!(:"text_#{code}", { fragment: fragment, limit: PublicRules::LIMIT }.compact) if code
        words
      end

      def look
        ask { |adapter| adapter.public_entry(@entry.external_id) } || refuse!(:gone)
      rescue Error => e
        refuse_for(e)
      end

      # What the platform shows is kept, whatever becomes of the answer.
      def write_down(shown, words, operation_id, seen)
        outcome = @connection.while_connected do
          PublicIntake.new(@connection).take(shown)
          @entry.lock!
          next :pressed_before if pressed_before?(operation_id)

          texts = @entry.public_texts.in_order.to_a
          # Not only what is new: a question may have got other words, and an answer
          # that was blocked or did not arrive may stand there after all.
          next :changed unless PublicPresenter.seen(texts) == seen

          PublicStanding.new(@entry, texts).refusal || begin_with(words, operation_id, texts)
        end
        return if outcome == :pressed_before

        outcome.is_a?(Inclamo::MarketplacePublicText) ? outcome : refuse!(outcome || :not_connected)
      end

      # After what it answers, whatever the two clocks say. A refused answer of the
      # same press leaves its name to this one, and is known as ours by the rest.
      def begin_with(words, operation_id, texts)
        refused = texts.find { |text| text.operation_id == operation_id }
        refused&.update!(operation_id: "#{operation_id}:#{refused.id}")
        @entry.public_texts.create!(author: 'shop', user: @user, text: words, state: 'sending', reason: Inclamo::MarketplacePublicText::UNLISTED,
                                    operation_id: operation_id, check_at: PublicChecks.next_look_at(0),
                                    written_at: [Time.current, texts.last.written_at + 0.001].max)
      end

      # A process that is killed here leaves the answer `sending`, and the next look
      # finds out.
      def send_out(answer)
        delivery = ask { |adapter| adapter.answer(@entry, answer.text) }
      rescue Refused # The shop was stopped since the look.
        turn_down(answer)
        raise
      rescue Error => e
        report(answer, e)
        return settle(answer) { answer.update!(state: 'unknown') } if e.outcome_unknown?

        turn_down(answer)
        refuse_for(e)
      else
        taken(answer, delivery)
      end

      def turn_down(answer)
        settle(answer) { answer.update!(state: 'refused', reason: Inclamo::MarketplacePublicText::TURNED_DOWN, check_at: nil) }
      end

      # The reading of the list may have brought it already, and not known it again.
      def taken(answer, delivery)
        settle(answer) do
          @entry.public_texts.where(external_id: delivery.external_id).delete_all
          answer.assign_attributes(external_id: delivery.external_id, state: STATES.fetch(delivery.state))
          answer.assign_attributes(reason: delivery.reason&.first(PublicIntake::MAX_REASON), check_at: nil) unless answer.in_review?
          answer.save!
        end
      end

      # A look may have found the answer meanwhile: then the platform's list knows
      # better. The shop may be gone with its inbox.
      def settle(answer)
        @connection.with_lock do
          answer.reload
          yield unless answer.external_id
        end
        PublicChecks.later(@entry)
      rescue ActiveRecord::RecordNotFound
        nil
      end

      def ask(&)
        Sending::Shop.new(@connection.id, @platform).ask(&)
      rescue NotSent
        refuse!(:not_connected)
      end

      def refuse_for(error)
        case error
        when Error::Unauthorized then refuse!(:not_connected)
        when Error::Forbidden then refuse!(:no_right)
        when Error::OverBudget then refuse!(:over_budget)
        when Error::Throttled then refuse!(:slow_down)
        when Error::NotFound then refuse!(:gone)
        when Error::Refused then error.reason ? refuse!(:refused, reason: error.reason.to_s) : refuse!(:refused_silently)
        else refuse!(:no_answer)
        end
      end

      def refuse!(code, facts = {})
        raise Refused.new(code, facts)
      end

      # Our errors quote nobody.
      def report(answer, error)
        Rails.logger.warn("[inclamo] #{@platform.key} did not take public answer #{answer.id} at once: #{error.class.name}: #{error.message}")
      end
    end
  end
end
