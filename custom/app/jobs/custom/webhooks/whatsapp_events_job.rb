# frozen_string_literal: true

# An event of Meta's with several messages or statuses is worked through one by
# one, instead of the first only. Prepended to Webhooks::WhatsappEventsJob
# through the extension hook Chatwoot calls at the end of the class.
module Custom::Webhooks::WhatsappEventsJob
  extend ActiveSupport::Concern

  prepended do
    # A failure can be reported before the message it is about has its id here.
    # It can also be about a message this helpdesk never sent, so not for long.
    retry_on Inclamo::WhatsappCloud::StatusBeforeMessage, wait: 10.seconds, attempts: 3 do |_job, error|
      Rails.logger.info("[WHATSAPP] #{error.message}")
    end
  end

  # The parts run here and not in jobs of their own, which would put the
  # messages of one customer in any order. Whatever the event is run again for,
  # what is already saved is not saved twice.
  def perform(params = {})
    parts = Inclamo::WhatsappCloud::EventParts.of(params)
    channel = inclamo_signed_channel(params) if parts.many?
    return super if channel.blank?

    failed = inclamo_own_parts(parts, channel).reject { |part| inclamo_done?(channel) { super(part) } }
    # One that fails does not hold up the others, and is tried again alone.
    failed.each { |part| self.class.perform_later(part) }
  end

  private

  # Whose secret the signature was checked with (Webhooks::WhatsappController):
  # the number the event begins with, else the one of the address.
  def inclamo_signed_channel(params)
    beginning = find_channel_from_whatsapp_business_payload(params) if params.dig(:entry, 0, :changes, 0)
    beginning || find_channel_by_url_param(params)
  end

  # Whoever may sign for one number could add messages for another shop's.
  def inclamo_own_parts(parts, channel)
    own, foreign = parts.partition { |part| find_channel_from_whatsapp_business_payload(part) == channel }
    Rails.logger.warn("[WHATSAPP] Ignored #{foreign.size} part(s) of an event that are not of channel #{channel.id}") if foreign.any?
    own
  end

  def inclamo_done?(channel)
    yield
    true
  rescue MutexApplicationJob::LockAcquisitionError
    # Another event of this customer is being worked on: the whole event waits,
    # or the customer's next message would get ahead of this one.
    raise
  rescue StandardError => e
    Rails.logger.error("[WHATSAPP] A part of an event of channel #{channel.id} failed and is tried again alone: #{e.class}")
    false
  end
end
