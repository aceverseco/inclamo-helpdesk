# frozen_string_literal: true

# The greeting and the out-of-office text of an inbox are not created where the
# platform of an external channel does not let them through
# (Inclamo::ExternalChannels::AutomaticTexts). Prepended through the extension
# hook at the end of Chatwoot's service.
module Custom::MessageTemplates::HookExecutionService
  private

  def should_send_greeting?
    super && Inclamo::ExternalChannels::AutomaticTexts.allowed?(:greeting, inbox)
  end

  def should_send_out_of_office_message?
    super && Inclamo::ExternalChannels::AutomaticTexts.allowed?(:out_of_office, inbox)
  end
end
