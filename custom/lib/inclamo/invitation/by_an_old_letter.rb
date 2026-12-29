# frozen_string_literal: true

module Inclamo
  class Invitation
    # Prepended to User (custom/config/overlay.rb): the first confirmation of an
    # e-mail by a letter turns what others made for the person into invitations
    # (Invitation.in_place_of_memberships), all of it or none.
    module ByAnOldLetter
      def confirm(*)
        return super if confirmed?

        transaction do
          super.tap { |done| Invitation.in_place_of_memberships(self) if done }
        end
      end
    end
  end
end
