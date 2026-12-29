# frozen_string_literal: true

# A person's yes: the press of the button on the invitation's page. The link
# has proved the mailbox, and who they are here is asked now. In this order;
# the first that applies ends it:
#   1. it cannot be accepted: the obstacle (Invitation#obstacle);
#   2. a person who proves themselves here already joins, and nothing of
#      theirs is changed: :accepted;
#   3. anybody else gave no name: :name_missing, or the helpdesk does not take
#      their password: :password_refused, by the sign-up page's rules;
#   4. they are made a user with both, or one nobody confirmed is made safe
#      first, out of every other account somebody put them in, and they join:
#      :welcome.
# 1 is asked again under the lock Chatwoot adds a person under, so of two
# presses one makes the membership, and all of 4 is done or none of it.
class Inclamo::Invitation::Answer
  # `lacking`: what a refused password lacks (WebsiteSignUp::PasswordRules).
  Result = Struct.new(:outcome, :lacking, keyword_init: true)

  ATTEMPTS = 3

  def initialize(invitation, name: nil, password: nil)
    @invitation = invitation
    @name = Inclamo::Provisioning::PersonName.read(name)
    @password = password.is_a?(String) ? password : ''
  end

  def call
    attempts ||= 0
    attempts += 1
    outcome = @invitation.obstacle || refused_as_new || join
    Result.new(outcome: outcome, lacking: @lacking)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
    # Another press, or a sign-up, made the user first: they are known now.
    retry if Inclamo::Provisioning::NewAccount.user_made_first?(e) && attempts < ATTEMPTS
    raise
  end

  private

  def refused_as_new
    return if @invitation.known?
    return :name_missing unless @name
    return if Inclamo::WebsiteSignUp::PasswordRules.taken?(@password, @invitation.email)

    @lacking = Inclamo::WebsiteSignUp::PasswordRules.lacking(@password)
    :password_refused
  end

  def join
    outcome = claimed = nil
    account = @invitation.account
    account.with_lock do
      # Withdrawn, replaced or answered while this press waited.
      @invitation = Inclamo::Invitation.find_by(id: @invitation.id)
      outcome = @invitation ? @invitation.obstacle : :gone
      next if outcome

      user, no_password, claimed = Inclamo::Provisioning::NewAccount.administrator(email: @invitation.email, name: @name, account: account)
      Inclamo::Provisioning::NewAccount.give_password(user, @password) if no_password
      AccountUser.create!(user: user, **@invitation.membership)
      outcome = no_password ? :welcome : :accepted
    end
    Inclamo::Provisioning::Claim.record(claimed, account_id: account.id)
    outcome
  end
end
