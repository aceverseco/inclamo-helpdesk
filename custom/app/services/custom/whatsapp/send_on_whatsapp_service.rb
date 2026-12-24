# frozen_string_literal: true

# A template is checked here before it is sent, and a refusal stays what it
# was. Whatsapp::SendOnWhatsappService has no extension hook, so this is
# prepended to it in custom/config/overlay.rb.
module Custom::Whatsapp::SendOnWhatsappService
  private

  def perform_reply
    # Saving a refused satisfaction survey starts this job too, which would send
    # it as a text or put another reason in place of Meta's. Staff's Retry
    # clears both the status and the reason first.
    return if message.failed? && message.external_error.present?
    return super if template_params.blank?

    check = Inclamo::WhatsappCloud::TemplateCheck.new(channel, template_params)
    problem = check.problem
    return inclamo_fail(problem) if problem

    begin
      super
    rescue ArgumentError => e
      inclamo_fail(check.bad_value(e))
    end
  end

  def inclamo_fail(reason)
    message.update!(status: :failed, external_error: reason)
  end
end
