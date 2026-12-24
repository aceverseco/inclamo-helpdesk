# frozen_string_literal: true

# What the overlay changes in Chatwoot's calls to the WhatsApp Cloud API.
# Prepended to Whatsapp::Providers::WhatsappCloudService through the extension
# hook Chatwoot calls at the end of the class.
module Custom::Whatsapp::Providers::WhatsappCloudService
  include Inclamo::WhatsappCloud::TemplateSync::Provider
end
