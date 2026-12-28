# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # Keeps from the earlier holder what a request of theirs would show after
      # Claim: it was let in with the user as they were, reads on, and would
      # answer with the API key Claim has just drawn or with the store's
      # account. The user is asked once more when the answer is ready and not
      # sent yet, so whatever it holds of after Claim is withheld and Rails
      # answers `409`.
      #
      # Included in ApplicationController and in the upload of a reply's files,
      # the one controller that answers a session or an API key and does not
      # descend from it (custom/config/overlay.rb).
      module AnswerGuard
        extend ActiveSupport::Concern

        included { after_action :inclamo_withhold_after_claim }

        private

        # The user a session or an API key belongs to is Chatwoot's
        # Current.user, `@user` or, in the sign-in's own controllers, `@resource`.
        def inclamo_withhold_after_claim
          claimed = [::Current.user, @user, @resource].grep(::User).find(&:inclamo_claimed_since_read?)
          raise ActiveRecord::StaleObjectError.new(claimed, 'read') if claimed
        end
      end
    end
  end
end
