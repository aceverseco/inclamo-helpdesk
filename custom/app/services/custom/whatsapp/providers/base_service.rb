# frozen_string_literal: true

# What becomes of a message WhatsApp did not take: it is failed, with a reason
# staff can read and without anything secret in it. Prepended to
# Whatsapp::Providers::BaseService through the extension hook Chatwoot calls at
# the end of the class.
module Custom::Whatsapp::Providers::BaseService
  # Chatwoot reads the answer as if it always were Meta's: the page of a
  # gateway in its place made the job fail and send the message again.
  def process_response(response, message)
    answer = inclamo_answer(response)
    if !response.success? || answer['error'].present?
      handle_error(response, message)
      return
    end

    sent = Array.wrap(answer['messages']).first
    id = sent['id'] if sent.is_a?(Hash)
    id.presence || inclamo_unanswered(message, "HTTP #{response.code} without a message id")
  end

  # `message` is nil for a recipient of a campaign: then the log is all there is.
  def handle_error(response, message)
    answer = inclamo_answer(response)
    words = Inclamo::WhatsappCloud::SafeText.call(inclamo_reason(response), whatsapp_channel)
    Rails.logger.error("[WHATSAPP] #{inclamo_subject(message)} was refused: #{inclamo_facts(answer) || "HTTP #{response.code}"} #{words}".strip)
    return if message.blank?

    inclamo_fail(message, words.presence || inclamo_words('refused', code: response.code))
  end

  private

  # Whether WhatsApp took the message is not known, so it is not sent again by
  # itself: only a person can look whether it arrived.
  def inclamo_unanswered(message, what)
    Rails.logger.error("[WHATSAPP] #{inclamo_subject(message)} has no answer: #{Inclamo::WhatsappCloud::SafeText.call(what, whatsapp_channel)}")
    inclamo_fail(message, inclamo_words('no_answer')) if message.present?
    nil
  end

  def inclamo_fail(message, words)
    message.external_error = words
    message.status = :failed
    message.save!
  end

  def inclamo_answer(response)
    answer = response.parsed_response
    answer.is_a?(Hash) ? answer : {}
  rescue StandardError
    # Not what its content type says.
    {}
  end

  # The words of the refusal, from where each provider writes them, or nil.
  def inclamo_reason(response)
    error_message(response)
  rescue StandardError
    nil
  end

  # What Meta's support asks for.
  def inclamo_facts(answer)
    error = answer['error']
    facts = error.slice('code', 'error_subcode', 'fbtrace_id').compact_blank if error.is_a?(Hash)
    facts.map { |name, value| "#{name} #{value}" }.join(', ') if facts.present?
  end

  def inclamo_subject(message)
    "#{message.present? ? "Message #{message.id || 'of a survey'}" : 'A campaign message'} of channel #{whatsapp_channel.id}"
  end

  def inclamo_words(key, **values)
    Inclamo::WhatsappCloud::Words.for(whatsapp_channel.account, "send_errors.#{key}", **values)
  end
end
