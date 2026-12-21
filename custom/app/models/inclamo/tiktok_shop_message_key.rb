# frozen_string_literal: true

# One TikTok Shop message the helpdesk has seen or sent (capability
# tiktok-shop-channel): received, pending (a send of ours in flight) or sent.
# The table's unique indexes on the shop and TikTok's message id, and on the
# shop and the notification id, make a second delivery of the same message
# fail to claim it, however the deliveries overlap.
class Inclamo::TiktokShopMessageKey < ApplicationRecord
  KINDS = %w[received pending sent].freeze

  enum :kind, KINDS.index_with(&:itself)

  validates :shop_id, presence: true
  validates :message_id, presence: true, unless: :pending?
  validates :nonce, presence: true, if: :pending?

  scope :for_shop, ->(shop_id) { where(shop_id: shop_id.to_s) }

  # Claims a message that arrived. The new row, or nil when this message (or
  # this notification) was claimed before: then it has been taken already.
  def self.claim_received(shop_id:, message_id:, notification_id: nil, tiktok_conversation_id: nil)
    create!(shop_id: shop_id.to_s, message_id: message_id.to_s, notification_id: notification_id.presence&.to_s,
            tiktok_conversation_id: tiktok_conversation_id&.to_s, kind: 'received')
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  # Whether TikTok's message is one the helpdesk already knows: received
  # before, or sent by the helpdesk.
  def self.known?(shop_id:, message_id:)
    for_shop(shop_id).exists?(message_id: message_id.to_s)
  end

  # A send of ours about to go out; its TikTok id is set by #mark_sent!
  # once TikTok answers.
  def self.begin_send!(shop_id:, tiktok_conversation_id:, chatwoot_message_id:)
    create!(shop_id: shop_id.to_s, tiktok_conversation_id: tiktok_conversation_id.to_s, chatwoot_message_id: chatwoot_message_id,
            kind: 'pending', nonce: SecureRandom.uuid)
  end

  # TikTok accepted the send and named the message. Raises
  # ActiveRecord::RecordNotUnique when the echo of the send was claimed first.
  def mark_sent!(message_id)
    update!(kind: 'sent', message_id: message_id.to_s, nonce: nil)
  end
end
