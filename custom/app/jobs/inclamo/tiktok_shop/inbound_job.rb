# frozen_string_literal: true

# One TikTok Shop webhook notification, processed off the request once the
# webhook has checked its signature (capability tiktok-shop-channel): a
# buyer's message, or a shop's cancelled authorization
# (Inclamo::TiktokShop::Inbound). The argument is the parsed body as TikTok
# sent it (string keys).
#
# A message that may be the echo of a send of ours still in flight is looked
# at again a few seconds later, until the send has returned. TikTok not
# answering, or two jobs taking the same message at once, tries again within
# minutes; a used up daily quota or a refused token (renewed every hour) tries
# again every hour for a day, since the reconcile job reads a conversation
# back only up to the first message it knows, and a newer message may have
# been taken meanwhile.
#
# The buyer's message is never logged: not by ActiveJob (log_arguments), and
# no failure reaches Sidekiq, whose error log and Sentry's Sidekiq context
# print a failed job's arguments. A failure is tried again, and once the
# attempts are used up only its class is logged.
#
# Does nothing on an installation without the TikTok Shop app
# (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::InboundJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  RECHECK_WAIT = 3.seconds
  # Beyond Inbound::Receive::IN_FLIGHT: by then the send is no longer in flight.
  MAX_RECHECKS = 30
  LATER_WAIT = 1.hour
  LATER_ATTEMPTS = 24

  # Handlers declared later take precedence: this one is for anything else.
  retry_on StandardError, wait: :polynomially_longer, attempts: 5 do |job, error|
    job.class.given_up(job, error)
  end
  retry_on Inclamo::TiktokShop::Error::Unavailable, Inclamo::TiktokShop::Error::Timeout, Inclamo::TiktokShop::Error::Throttled,
           wait: :polynomially_longer, attempts: 5 do |job, error|
    job.class.given_up(job, error)
  end
  retry_on ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked, wait: 1.second, attempts: 3 do |job, error|
    job.class.given_up(job, error)
  end
  # Declared after Throttled, so it is the one that applies to its subclass.
  retry_on Inclamo::TiktokShop::Error::QuotaExceeded, Inclamo::TiktokShop::Error::Unauthorized,
           wait: LATER_WAIT, attempts: LATER_ATTEMPTS do |job, error|
    job.class.given_up(job, error)
  end
  discard_on Inclamo::TiktokShop::Error::NotConfigured do |job, error|
    job.class.given_up(job, error)
  end

  # The error's class and TikTok's code only: an error's message may quote
  # what the buyer sent.
  def self.given_up(job, error)
    code = error.respond_to?(:code) ? error.code : nil
    Rails.logger.warn("[inclamo tiktok shop] notification not taken after #{job.executions} attempts: #{error.class.name}#{" (#{code})" if code}")
  end

  def perform(notification, rechecks = 0)
    return unless Inclamo::TiktokShop.configured?

    result = Inclamo::TiktokShop::Inbound.notification(notification)
    return unless result == :in_flight && rechecks < MAX_RECHECKS

    self.class.set(wait: RECHECK_WAIT).perform_later(notification, rechecks + 1)
  end
end
