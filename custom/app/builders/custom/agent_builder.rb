# frozen_string_literal: true

# Adding a person to an account, one by one or several at once. On a hosted
# installation a person who is a user already, with an e-mail they confirmed, is
# asked first: no membership is made, they get a letter, and the answer is the
# invitation in place of the user (Inclamo::Invitation). Anybody else is added as
# before, with Chatwoot's own invitation, and everybody is on an installation
# without the store app.
#
# Prepended through the extension hook at the end of Chatwoot's builder.
module Custom::AgentBuilder
  def perform
    user = super
    return user unless @invitation

    Inclamo::Invitation::LetterJob.perform_later @invitation.name
    @invitation
  end

  private

  # A person who is in the account already is refused here as before, and the
  # letter is one of those the account may send in a day.
  def create_account_user
    return super unless Inclamo::Provisioning.enabled? && @user.confirmed?

    membership = AccountUser.new({ account: account, user: @user, inviter: inviter, role: role, availability: availability,
                                   auto_offline: auto_offline }.compact)
    membership.validate!
    reserve_invitation_email_capacity
    @invitation = Inclamo::Invitation.ask(membership)
  end
end
