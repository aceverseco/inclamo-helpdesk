# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # What the platform leaves for the words of a draft beside what the helpdesk
      # adds to them: the AI marker of a public reply, the introduction of a
      # private message, a product's title, price and address.
      module Room
        # Any one character is of the same length in every unit.
        ANY = 'x'

        module_function

        # { limit:, unit: }, or nil where the platform's rule is not known, or
        # the action has no words.
        def of(proposal)
          rules = proposal.comment.platform_rules
          return reply(proposal, rules) if proposal.reply?
          return unless proposal.private? && proposal.added_length

          { limit: rules.private_text_limit - proposal.added_length, unit: rules.private_text_unit }
        end

        # What is added to a private message, kept with the proposal: the store
        # is not asked for the product again to show a draft.
        def added(proposal, product, rules)
          whole = Carrier.private_text(proposal.dup.tap { |one| one.proposed_text = ANY }, product)
          (product ? product.offer.text_length(whole, rules) : rules.private_text_length(whole)) - rules.private_text_length(ANY)
        end

        def reply(proposal, rules)
          return unless rules.reply_text_limit

          added = rules.public_text(proposal.comment, Marker.add(ANY, proposal.language))
          { limit: rules.reply_text_limit - rules.reply_text_length(added) + rules.reply_text_length(ANY), unit: rules.reply_text_unit }
        end
        private_class_method :reply
      end
    end
  end
end
