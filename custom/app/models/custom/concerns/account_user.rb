# frozen_string_literal: true

# A person who left an account, or was removed, comes back by a new invitation
# only: one that still waits for them there goes with the membership
# (Inclamo::Invitation). Included through Chatwoot's extension hook,
# `AccountUser.include_mod_with('Concerns::AccountUser')`.
module Custom::Concerns::AccountUser
  extend ActiveSupport::Concern

  included do
    after_destroy_commit :withdraw_inclamo_invitation
  end

  private

  def withdraw_inclamo_invitation
    Inclamo::Invitation.withdraw(account_id, user_id)
  end
end
