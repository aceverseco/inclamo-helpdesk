# frozen_string_literal: true

# The account's own limit of users, when the store app gave it one
# (Inclamo::UserLimit), in place of the installation's. Chatwoot's Community
# Edition answers every account with ChatwootApp.max_limit and leaves
# `accounts.limits` to its Enterprise edition, which this product never ships;
# Chatwoot's check of a new user (AgentBuilder) reads what this answers.
#
# And the account's letters of a day, when it has a number of them
# (Inclamo::AccountLetters): Chatwoot counts them for every account and refuses
# what is over the limit on its own cloud only (AccountEmailRateLimitable).
#
# Prepended through Chatwoot's extension hook,
# `Account.prepend_mod_with('Account')` (app/models/account.rb:247).
module Custom::Account
  def usage_limits
    limit = Inclamo::UserLimit.of(self)
    limit ? super.merge(agents: limit) : super
  end

  def email_rate_limit
    Inclamo::AccountLetters.limit(self) || super
  end

  def within_email_rate_limit?
    return super unless Inclamo::AccountLetters.limit(self)
    return true if emails_sent_today < email_rate_limit

    log_email_limit_reached
    false
  end

  def reserve_email_send_capacity(count = 1)
    return super unless Inclamo::AccountLetters.limit(self)

    # Nothing is answered when another letter was counted at the same moment.
    reservation = attempt_email_capacity_reservation(count) until reservation.present?
    return true unless reservation == :limit_exceeded

    log_email_limit_reached
    false
  end

  private

  def log_email_limit_reached
    super
    Inclamo::AccountLetters.alarm(self)
  end
end
