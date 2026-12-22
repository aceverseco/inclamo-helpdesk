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
  # once TikTok answers, or by #claim_echo! when its echo comes first or
  # TikTok's answer never comes. `fingerprint` is what it says (.fingerprint).
  def self.begin_send!(shop_id:, tiktok_conversation_id:, chatwoot_message_id:, fingerprint: nil)
    create!(shop_id: shop_id.to_s, tiktok_conversation_id: tiktok_conversation_id.to_s, chatwoot_message_id: chatwoot_message_id,
            kind: 'pending', nonce: SecureRandom.uuid, fingerprint: fingerprint)
  end

  # A digest of a message's type and content as Send Message takes it and
  # TikTok echoes it: the text, the image's address or the card's id. Nil
  # for anything else.
  def self.fingerprint(type, content)
    content = content.to_h.stringify_keys
    value = case type.to_s
            when 'TEXT' then content['content']
            when 'IMAGE' then content['url']
            when 'PRODUCT_CARD' then content['product_id']
            when 'ORDER_CARD' then content['order_id']
            end
    Digest::SHA256.hexdigest("#{type}\n#{value}") if value.present?
  end

  # The oldest pending send of ours in the conversation that says what the
  # echo says, within `since`, now names TikTok's message. True when this
  # call claimed it.
  def self.claim_echo!(shop_id:, tiktok_conversation_id:, fingerprint:, message_id:, since:)
    return false if fingerprint.blank?

    key = for_shop(shop_id).pending.where(tiktok_conversation_id: tiktok_conversation_id.to_s, fingerprint: fingerprint, created_at: since..)
                           .order(:id).first
    return false unless key

    where(id: key.id, kind: 'pending').update_all(kind: 'sent', message_id: message_id.to_s, nonce: nil, updated_at: Time.current).positive? # rubocop:disable Rails/SkipsModelValidations
  rescue ActiveRecord::RecordNotUnique
    false
  end

  # TikTok accepted the send and named the message. Raises
  # ActiveRecord::RecordNotUnique when the echo of the send was claimed first.
  def mark_sent!(message_id)
    update!(kind: 'sent', message_id: message_id.to_s, nonce: nil)
  end
end
