# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # Keeps what Claim did from being undone by a request that began before
      # it: one that came with a session, an API key or a letter Claim makes
      # useless, was let in with the user as they were, and would write a
      # password, a key, a session, a second factor or a change of email over
      # the claimed user, or delete them, once Claim is done. It is refused, and
      # Rails answers `409`.
      #
      # Included in the three models that hold a user's sign-in: User,
      # AccessToken and NotificationSubscription (custom/config/overlay.rb).
      # What such a request would show is AnswerGuard's.
      module Guard
        extend ActiveSupport::Concern

        included do
          before_update :inclamo_refuse_after_claim
          before_create :inclamo_refuse_after_claim, if: -> { is_a?(::NotificationSubscription) }
          # First of all, before anything of the user's is taken away.
          before_destroy :inclamo_refuse_after_claim, prepend: true, if: -> { is_a?(::User) }
        end

        private

        def inclamo_refuse_after_claim
          raise ActiveRecord::StaleObjectError.new(self, 'write') if inclamo_user_as_known&.inclamo_claimed_since_read?(lock: true)
        end

        # The user as the request that is writing read them, nil for a key that
        # is no user's.
        def inclamo_user_as_known
          return self if is_a?(::User)
          return if is_a?(::AccessToken) && owner_type != 'User'

          id = is_a?(::AccessToken) ? owner_id : user_id
          ::Current.user.is_a?(::User) && ::Current.user.id == id ? ::Current.user : ::User.find_by(id: id)
        end
      end
    end
  end
end
