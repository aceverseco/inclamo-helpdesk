# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # Keeps what Claim did from being undone by a request that began before
      # it: one that came with a session, an API key or a letter Claim makes
      # useless, was let in with the user as they were, and would write a
      # password, a key, a session or a change of email over the claimed user
      # once Claim is done. Such a write is refused, and Rails answers `409`.
      #
      # Included in the three models that hold a user's sign-in: User,
      # AccessToken and NotificationSubscription (custom/config/overlay.rb). It
      # asks the database only for a writer who knows the user as unconfirmed.
      # The user's row is locked first, as Claim does: the write is either
      # finished before Claim, which then replaces it, or finds Claim done. A
      # user who confirmed by their own letter meanwhile has the password they
      # had, and is written as before.
      module Guard
        extend ActiveSupport::Concern

        included do
          before_update :inclamo_refuse_after_claim
          before_create :inclamo_refuse_after_claim, if: -> { is_a?(::NotificationSubscription) }
        end

        private

        def inclamo_refuse_after_claim
          known = inclamo_user_as_known
          return if known.nil? || known.confirmed_at_in_database

          confirmed_at, password = ::User.lock.where(id: known.id).pick(:confirmed_at, :encrypted_password)
          return if confirmed_at.nil? || password == known.encrypted_password_in_database

          raise ActiveRecord::StaleObjectError.new(self, 'write')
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
