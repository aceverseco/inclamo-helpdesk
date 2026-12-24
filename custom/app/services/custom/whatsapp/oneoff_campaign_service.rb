# frozen_string_literal: true

# A campaign sends only templates that pass the check of every other template
# message. Its recipients have no message here to be marked, so the log says
# why one was left out. Prepended to Whatsapp::OneoffCampaignService through the
# extension hook Chatwoot calls at the end of the class.
module Custom::Whatsapp::OneoffCampaignService
  private

  def send_whatsapp_template_message(to:, template_params:)
    problem = Inclamo::WhatsappCloud::TemplateCheck.new(channel, template_params).problem
    return super if problem.nil?

    Rails.logger.warn("[WHATSAPP] Campaign #{campaign.id} left out a recipient: #{problem}")
    nil
  end
end
