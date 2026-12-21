# frozen_string_literal: true

# One TikTok Shop webhook notification, processed off the request once the
# webhook has checked its signature (capability tiktok-shop-channel): a
# buyer's message, or a shop's cancelled authorization
# (Inclamo::TiktokShop::Inbound). The argument is the parsed body as TikTok
# sent it (string keys).
#
# A message that may be the echo of a send of ours still in flight is looked
# at again a few seconds later, until the send has returned. TikTok not
# answering, or two jobs taking the same message at once, tries again; a used
# up daily quota or a refused token does not, and the reconcile job reads the
# message back later. The buyer's message is not written to the job log.
#
# Does nothing on an installation without the TikTok Shop app
# (Inclamo::TiktokShop.configured?).
class Inclamo::TiktokShop::InboundJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  RECHECK_WAIT = 3.seconds
  # Beyond Inbound::Receive::IN_FLIGHT: by then the send is no longer in flight.
  MAX_RECHECKS = 30

  retry_on Inclamo::TiktokShop::Error::Unavailable, Inclamo::TiktokShop::Error::Timeout, Inclamo::TiktokShop::Error::Throttled,
           wait: :polynomially_longer, attempts: 5
  retry_on ActiveRecord::RecordNotUnique, ActiveRecord::Deadlocked, wait: 1.second, attempts: 3
  # Declared after Throttled, so it is the one that applies to its subclass.
  discard_on Inclamo::TiktokShop::Error::QuotaExceeded, Inclamo::TiktokShop::Error::Unauthorized,
             Inclamo::TiktokShop::Error::NotConfigured do |_job, error|
    Rails.logger.warn("[inclamo tiktok shop] notification left to the reconcile job: #{error.class.name}")
  end

  def perform(notification, rechecks = 0)
    return unless Inclamo::TiktokShop.configured?

    result = Inclamo::TiktokShop::Inbound.notification(notification)
    return unless result == :in_flight && rechecks < MAX_RECHECKS

    self.class.set(wait: RECHECK_WAIT).perform_later(notification, rechecks + 1)
  end
end
