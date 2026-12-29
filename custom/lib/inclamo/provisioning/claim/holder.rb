# frozen_string_literal: true

module Inclamo
  module Provisioning
    class Claim
      # Lets a user tell whether Claim has come between: a request reads its
      # user when it lets the caller in, and Claim may be done before the
      # request is. A user read, or saved, while unconfirmed remembers the
      # password it had then. It remembers it through a reload too, since
      # Chatwoot reads the user anew in the middle of a request (a second factor
      # being turned on, a picture being removed) and what the caller was let in
      # with is still the earlier sign-in.
      #
      # Included in User (custom/config/overlay.rb). It costs a query only for a
      # user who was unconfirmed when read.
      module Holder
        extend ActiveSupport::Concern

        included do
          after_find :inclamo_remember_unconfirmed
          after_save :inclamo_remember_unconfirmed
        end

        # Whether Claim has made this user safe since they were read. Somebody
        # who confirmed by their own letter meanwhile has the password they had.
        # With `lock` their row is locked first, as Claim does, for a caller who
        # is about to write: that write is either finished before Claim, which
        # then replaces it, or finds Claim done.
        def inclamo_claimed_since_read?(lock: false)
          return false if @inclamo_unconfirmed_password.nil?

          row = ::User.uncached { ::User.lock(lock).where(id: id).pick(:confirmed_at, :encrypted_password) }
          row.present? && row.first.present? && row.last != @inclamo_unconfirmed_password
        end

        private

        # A user read with some of the columns only is not one a request came
        # with, and remembers nothing.
        def inclamo_remember_unconfirmed
          known = has_attribute?(:confirmed_at) && has_attribute?(:encrypted_password)
          @inclamo_unconfirmed_password = (encrypted_password if known && confirmed_at.nil?)
        end
      end
    end
  end
end
