# frozen_string_literal: true

# When the next letter that invites goes to a mailbox, whoever asks and however
# its address is spelled (Provisioning::Mailbox): at most MAXIMUM of them in
# PERIOD, and of one account at most one. Who comes later gets the next free
# time, and keeps it whatever others ask meanwhile.
#
# Redis has, under the mailbox's digest, the time of each account's newest
# letter, gone or to come. They are apart from the places of the sign-up page
# (WebsiteSignUp::LetterLimit): inviting somebody does not keep them from an
# account of their own.
class Inclamo::Invitation::LetterTurn
  MAXIMUM = 3
  PERIOD = 1.hour
  KEY = 'INCLAMO_INVITATION_LETTERS::%<mailbox>s'

  # Now, or a time to come.
  attr_reader :time

  # For the rest of the transaction it is made in, nobody else gets a turn at the
  # mailbox. An account whose letter is still to go has that letter's turn.
  def initialize(email, account_id)
    mailbox = Inclamo::Provisioning::Mailbox.digest(email)
    ApplicationRecord.connection.execute("SELECT pg_advisory_xact_lock(#{mailbox.first(15).to_i(16)})")
    @key = format(KEY, mailbox: mailbox)
    @account_id = account_id
    @time = own&.future? ? own : [Time.current, *[own, nth_newest].compact.map { |letter| letter + PERIOD }].max
  end

  def take
    Redis::Alfred.zadd(@key, time.to_f, @account_id)
    Redis::Alfred.expire(@key, Inclamo::Invitation::LIFETIME.to_i)
  end

  private

  def own
    @own ||= at(Redis::Alfred.zscore(@key, @account_id))
  end

  def nth_newest
    at(Redis::Alfred.with { |redis| redis.zrevrange(@key, MAXIMUM - 1, MAXIMUM - 1, with_scores: true) }.first&.last)
  end

  def at(score)
    Time.zone.at(score) if score
  end
end
