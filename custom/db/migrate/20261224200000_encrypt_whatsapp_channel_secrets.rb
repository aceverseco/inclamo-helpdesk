# frozen_string_literal: true

# The secrets inside `channel_whatsapp.provider_config` (the access token, the
# app secret, the two-step PIN) were plain text. New ones are encrypted as they
# are saved (Inclamo::WhatsappCloud::ProviderConfigType); this encrypts those
# saved before. The other keys of the column stay as they are, and nothing is
# asked of Meta. An installation without encryption keys keeps plain values; when
# it gets the keys, each number is encrypted the next time it is saved.
#
# Undoing it writes plain values again: do that, with the same encryption keys,
# before going back to a version of the application that reads the column as it
# stands. It would otherwise send the encrypted text to Meta as the token.
class EncryptWhatsappChannelSecrets < ActiveRecord::Migration[7.1]
  # The table alone, without the channel's validations, callbacks and type.
  class StoredChannel < ActiveRecord::Base
    self.table_name = 'channel_whatsapp'
  end

  def up
    unless Chatwoot.encryption_configured?
      say 'encryption is not configured on this installation; the secrets of WhatsApp inboxes stay as they are'
      return
    end

    rewrite { |stored| type.serialize(type.deserialize(stored)) }
  end

  def down
    rewrite { |stored| ActiveSupport::JSON.encode(type.deserialize(stored)) }
  end

  private

  # Row by row under a lock, so that nothing saved meanwhile is lost. A row that
  # cannot be read with the installation's keys is left as it is and named.
  def rewrite
    StoredChannel.where("jsonb_typeof(provider_config) = 'object'").find_each do |channel|
      channel.with_lock do
        config = yield(channel.provider_config_before_type_cast)
        StoredChannel.where(id: channel.id).update_all(['provider_config = ?::jsonb', config])
      end
    rescue ActiveRecord::Encryption::Errors::Base => e
      say "WhatsApp channel #{channel.id} was left as it is: #{e.class.name}"
    end
  end

  def type
    @type ||= Inclamo::WhatsappCloud::ProviderConfigType.new(strict: true)
  end
end
