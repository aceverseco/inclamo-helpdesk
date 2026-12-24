# frozen_string_literal: true

# Browsers keep the list of inboxes, which held the secrets of WhatsApp numbers
# until now (Inclamo::WhatsappCloud::Secrets). A new cache key makes every
# dashboard of these accounts fetch the list again and drop its copy.
class DropCachedWhatsappInboxes < ActiveRecord::Migration[7.1]
  def up
    Account.where(id: Channel::Whatsapp.select(:account_id)).find_each { |account| account.update_cache_key('inbox') }
  end

  def down; end
end
