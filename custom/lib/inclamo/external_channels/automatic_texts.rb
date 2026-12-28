# frozen_string_literal: true

module Inclamo
  module ExternalChannels
    # The texts the helpdesk sends by itself in an external channel's inbox: one
    # the platform does not let through is not created at all, so that nobody
    # finds a failed message no one wrote. What a platform lets through is its
    # entry's to say (`allows?`); an inbox of no external channel is as it was.
    # Chatwoot's greeting and out-of-office text ask in
    # Custom::MessageTemplates::HookExecutionService; the other two classes have
    # no extension hook and are prepended in custom/config/overlay.rb.
    module AutomaticTexts
      def self.allowed?(what, inbox)
        entry = ExternalChannels.for(inbox)
        entry.nil? || entry.allows?(what)
      end

      # MessageTemplates::Template::AutoResolve: the account's text to a
      # conversation that is resolved because nobody wrote.
      module AutoResolve
        def perform
          super if AutomaticTexts.allowed?(:auto_resolve, conversation.inbox)
        end
      end

      # CsatSurveyService: the satisfaction survey, a link of ours.
      module Survey
        private

        def csat_enabled?
          super && AutomaticTexts.allowed?(:survey, inbox)
        end
      end
    end
  end
end
