# frozen_string_literal: true

# Saving a WhatsApp inbox: the dashboard sends the whole configuration back
# without the secrets, which it was never given, so the stored ones are kept.
# Prepended through the extension hook at the end of Chatwoot's controller.
module Custom::Api::V1::Accounts::InboxesController
  private

  def permitted_params(channel_attributes = [])
    super.tap do |permitted|
      config = permitted.dig(:channel, :provider_config)
      next if config.nil? || !inclamo_whatsapp?(permitted)

      kept = Inclamo::WhatsappCloud::Secrets.keep(config, @inbox&.channel&.provider_config)
      permitted[:channel][:provider_config] = ActionController::Parameters.new(kept).permit!
    end
  end

  def inclamo_whatsapp?(permitted)
    @inbox ? @inbox.whatsapp? : permitted.dig(:channel, :type) == 'whatsapp'
  end

  # A refusal of ours carries its code beside the sentence.
  def render_record_invalid(exception)
    problem = Inclamo::WhatsappCloud::SetupError.behind(exception)
    return super unless problem

    log_handled_error(exception)
    render json: { error: problem.code, message: problem.message, attributes: exception.record.errors.attribute_names },
           status: :unprocessable_entity
  end
end
