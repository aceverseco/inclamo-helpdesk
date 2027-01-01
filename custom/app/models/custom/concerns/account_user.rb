# frozen_string_literal: true

# A person who came into an account has nothing to answer there any more: an
# invitation that waits for them is theirs now, and its link leads to the
# account (Inclamo::Invitation). One who left it, or was removed, comes back by a
# new invitation only: theirs goes with the membership.
#
# Included through Chatwoot's extension hook,
# `AccountUser.include_mod_with('Concerns::AccountUser')`.
module Custom::Concerns::AccountUser
  extend ActiveSupport::Concern

  included do
    with_options if: -> { Inclamo::Provisioning.enabled? && Inclamo::Invitation.kept? } do
      after_create { inclamo_invitations.update_all(user_id: user_id) } # rubocop:disable Rails/SkipsModelValidations
      after_destroy { inclamo_invitations.or(Inclamo::Invitation.where(account_id: account_id, user_id: user_id)).delete_all }
    end
  end

  private

  def inclamo_invitations
    Inclamo::Invitation.where(account_id: account_id, email: user&.email)
  end
end
