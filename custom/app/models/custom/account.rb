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

  # The day's number, and for a letter that is no answer to a visitor, while its
  # place is taken, the part of it that such a letter may use.
  def email_rate_limit
    number = @inclamo_beside_answers ? Inclamo::AccountLetters.limit_beside_answers(self) : Inclamo::AccountLetters.limit(self)
    number || super
  end

  # Whether one more letter may go that is no answer to a visitor.
  def within_email_rate_limit?
    return super unless Inclamo::AccountLetters.limit(self)
    return true if emails_sent_today < Inclamo::AccountLetters.limit_beside_answers(self)

    log_email_limit_reached
    false
  end

  # Chatwoot counts a letter here when it is queued. Where there is a limit it
  # counts when it goes (Inclamo::AccountLetters::Receivers).
  def increment_email_sent_count
    super unless Inclamo::AccountLetters.limit(self)
  end

  # `kind` is one of Inclamo::AccountLetters::Kinds.
  def reserve_email_send_capacity(count = 1, kind: 'invitations')
    return super(count) unless Inclamo::AccountLetters.limit(self)

    @inclamo_beside_answers = kind != 'answers'
    # Nothing is answered when another letter was counted at the same moment.
    reservation = attempt_email_capacity_reservation(count) until reservation.present?
    if reservation == :limit_exceeded
      log_email_limit_reached
      return false
    end

    Inclamo::AccountLetters::Kinds.count(id, kind, count)
    true
  ensure
    @inclamo_beside_answers = false
  end

  # The letters were reserved, and the mail server did not take them.
  def give_back_email_send_capacity(count, kind:)
    return unless Inclamo::AccountLetters.limit(self)

    Redis::Alfred.with { |redis| redis.decrby(email_count_cache_key, count) }
    Inclamo::AccountLetters::Kinds.count(id, kind, -count)
  end

  private

  def log_email_limit_reached
    super
    Inclamo::AccountLetters.alarm(self)
  end
end
