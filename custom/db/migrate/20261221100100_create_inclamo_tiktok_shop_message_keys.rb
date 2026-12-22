# frozen_string_literal: true

# The TikTok Shop messages the helpdesk has seen or sent, so that each is
# taken once (capability tiktok-shop-channel). TikTok delivers a webhook at
# least once, and the helpdesk's own sends come back on the webhook, sometimes
# before the send call returned; Chatwoot's messages.source_id is not unique.
#
#   received  a message that arrived (webhook or reconcile), kept or dropped
#   pending   a send of ours in flight: its TikTok id is not known yet
#   sent      a send of ours that TikTok accepted, with its TikTok id
class CreateInclamoTiktokShopMessageKeys < ActiveRecord::Migration[7.1]
  def change
    create_table :inclamo_tiktok_shop_message_keys do |t|
      t.string :shop_id, null: false
      # TikTok's message id; empty only while a send is pending.
      t.string :message_id
      # TikTok's tts_notification_id of the delivery that brought the message.
      t.string :notification_id
      t.string :tiktok_conversation_id
      t.string :kind, null: false
      t.bigint :chatwoot_message_id
      # Names one pending send of ours until TikTok answers it.
      t.string :nonce
      # A digest of what a send of ours says (its type and content), so that
      # its echo is known even when TikTok never answered the send.
      t.string :fingerprint
      t.timestamps
    end

    add_index :inclamo_tiktok_shop_message_keys, [:shop_id, :message_id], unique: true, where: 'message_id IS NOT NULL',
                                                                          name: 'index_inclamo_tiktok_shop_message_keys_on_message'
    add_index :inclamo_tiktok_shop_message_keys, [:shop_id, :notification_id], unique: true, where: 'notification_id IS NOT NULL',
                                                                               name: 'index_inclamo_tiktok_shop_message_keys_on_notification'
    add_index :inclamo_tiktok_shop_message_keys, :nonce, unique: true, where: 'nonce IS NOT NULL'
    add_index :inclamo_tiktok_shop_message_keys, [:shop_id, :tiktok_conversation_id, :kind],
              name: 'index_inclamo_tiktok_shop_message_keys_on_conversation'
    add_index :inclamo_tiktok_shop_message_keys, :chatwoot_message_id
  end
end
