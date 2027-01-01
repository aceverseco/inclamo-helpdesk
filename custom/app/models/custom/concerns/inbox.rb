# frozen_string_literal: true

# Deleting the inbox of an external channel (Inclamo::ExternalChannels)
# disconnects it from its platform first: a TikTok Shop's tokens are erased
# before the inbox goes, so nothing is received or sent for it afterwards.
#
# Included through Chatwoot's extension hook,
# `Inbox.include_mod_with('Concerns::Inbox')` (app/models/inbox.rb:283).
module Custom::Concerns::Inbox
  extend ActiveSupport::Concern

  included do
    before_destroy :inclamo_disconnect_external_channel, prepend: true
  end

  private

  def inclamo_disconnect_external_channel
    Inclamo::ExternalChannels.for(self)&.inbox_deleted!
  end
end
