# frozen_string_literal: true

# The inboxes offered for starting a conversation with a contact. Chatwoot
# offers every API inbox; one of an external channel is left out where its
# platform lets nobody write first (Inclamo::ExternalChannels, `allows?`).
# Prepended through the extension hook at the end of Chatwoot's service.
module Custom::Contacts::ContactableInboxesService
  private

  def api_contactable_inbox(inbox)
    entry = Inclamo::ExternalChannels.for(inbox)
    super if entry.nil? || entry.allows?(:start_conversation)
  end
end
