# frozen_string_literal: true

# The account's own limit of users, when the store app gave it one
# (Inclamo::UserLimit), in place of the installation's. Chatwoot's Community
# Edition answers every account with ChatwootApp.max_limit and leaves
# `accounts.limits` to its Enterprise edition, which this product never ships;
# Chatwoot's check of a new user (AgentBuilder) reads what this answers.
#
# And the account's letters of a day, when it has a number of them
# (Inclamo::AccountLetters): Chatwoot counts them for every account and refuses
# what is over the limit on its own cloud only (AccountEmailRateLimitable). Its
# question whether there is one more, within_email_rate_limit?, is left as it is,
# for it is asked before a notice to the account's own people as well, and none of
# those is a letter of the day.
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

  # Whether one more letter may go that is no answer to a visitor.
  def inclamo_letter_left?
    return true unless Inclamo::AccountLetters.limit(self)
    return true if Redis::Alfred.with { |redis| inclamo_room?(redis, 1, 'invitations') }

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

    # Nothing is answered when another letter was counted at the same moment.
    reserved = inclamo_reserve(count, kind) until reserved.present?
    return true unless reserved == :limit_exceeded

    log_email_limit_reached
    false
  end

  # The letters were reserved, and the mail server did not take them.
  def give_back_email_send_capacity(count, kind:)
    return unless Inclamo::AccountLetters.limit(self)

    Redis::Alfred.with do |redis|
      redis.multi do |transaction|
        transaction.decrby(email_count_cache_key, count)
        Inclamo::AccountLetters::Kinds.count(id, kind, -count, transaction)
      end
    end
  end

  private

  # Chatwoot's own attempt (attempt_email_capacity_reservation), with the kinds
  # asked for and counted in the same step.
  def inclamo_reserve(count, kind)
    Redis::Alfred.with do |redis|
      redis.watch(email_count_cache_key, Inclamo::AccountLetters::Kinds.key(id)) do
        unless inclamo_room?(redis, count, kind)
          redis.unwatch
          next :limit_exceeded
        end

        redis.multi do |transaction|
          transaction.incrby(email_count_cache_key, count)
          transaction.expire(email_count_cache_key, AccountEmailRateLimitable::OUTBOUND_EMAIL_TTL)
          Inclamo::AccountLetters::Kinds.count(id, kind, count, transaction)
        end
      end
    end
  end

  # In the day's number, and in what answers to visitors, or all other letters,
  # may take of it.
  def inclamo_room?(redis, count, kind)
    number = email_rate_limit
    sent = redis.get(email_count_cache_key).to_i
    answers = redis.hget(Inclamo::AccountLetters::Kinds.key(id), 'answers').to_i
    of_its_sort = kind == 'answers' ? answers : sent - answers
    sent + count <= number && of_its_sort + count <= Inclamo::AccountLetters.part(number)
  end

  def log_email_limit_reached
    super
    Inclamo::AccountLetters.alarm(self)
  end
end
