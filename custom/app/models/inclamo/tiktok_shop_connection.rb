# frozen_string_literal: true

# A TikTok Shop an account connected for its buyer chat (capability
# tiktok-shop-channel), with the tokens of the seller's authorization and the
# API inbox that carries the shop's conversations. A shop is connected to at
# most one account of the installation at a time: the validation below says
# so to a person, the partial unique index of the table holds it under
# concurrency. Where TikTok's ids live in Chatwoot is
# Inclamo::TiktokShop::Mapping; the calls go through
# Inclamo::TiktokShop::Client.for_connection(connection).
class Inclamo::TiktokShopConnection < ApplicationRecord
  STATUSES = %w[connected expired revoked disconnected].freeze
  ACTIVE_STATUS = 'connected'

  belongs_to :account
  belongs_to :inbox, optional: true
  has_many :products, class_name: 'Inclamo::TiktokShopProduct', foreign_key: :connection_id, inverse_of: :connection, dependent: :delete_all

  # Declared unconditionally: without encryption keys a save that holds a
  # token fails instead of storing plain text. The validation below turns that
  # into a clear refusal.
  encrypts :access_token
  encrypts :refresh_token

  enum :status, STATUSES.index_with(&:itself)

  scope :active, -> { where(status: ACTIVE_STATUS) }

  validates :shop_id, presence: true, uniqueness: { scope: :account_id }
  validates :granted_scopes, exclusion: { in: [nil] }
  validate :shop_connected_once, if: :connected?
  validate :encryption_must_be_configured, if: :holds_tokens?

  def self.active_for_shop(shop_id)
    active.find_by(shop_id: shop_id.to_s)
  end

  def active?
    connected?
  end

  # A new grant from TikTok's authorization server (Inclamo::TiktokShop::Token).
  def apply_grant!(grant)
    update!(access_token: grant.access_token, access_token_expires_at: grant.access_token_expires_at,
            refresh_token: grant.refresh_token, refresh_token_expires_at: grant.refresh_token_expires_at,
            seller_base_region: grant.seller_base_region.presence || seller_base_region,
            granted_scopes: grant.granted_scopes.presence || granted_scopes, last_error: nil)
  end

  # The seller cancelled the authorization (TikTok's deauthorization event,
  # or a token TikTok no longer accepts).
  def revoke!(reason = 'revoked', hand_over: true)
    stop!('revoked', reason, hand_over: hand_over)
  end

  # An administrator disconnected the shop, or its inbox was deleted.
  def disconnect!(reason = nil, hand_over: true)
    stop!('disconnected', reason, hand_over: hand_over)
  end

  # The authorization ran out without being renewed.
  def expire!(reason = 'authorization_expired', hand_over: true)
    stop!('expired', reason, hand_over: hand_over)
  end

  # Never prints the tokens.
  def inspect
    "#<#{self.class.name} id=#{id.inspect} account_id=#{account_id.inspect} shop_id=#{shop_id.inspect} status=#{status.inspect} inbox_id=#{inbox_id.inspect}>"
  end

  private

  # The tokens are erased and the shop's inbox stops: nothing is received or
  # sent for a connection that is not active (the webhook, the reconcile job
  # and the send all look at the status), and the conversations the AI agent
  # holds there are handed to the team with Chatwoot's own handover, since
  # nothing more can reach the buyer from them.
  def stop!(new_status, reason, hand_over:)
    transaction do
      update!(status: new_status, last_error: reason&.to_s&.first(100), access_token: nil, access_token_expires_at: nil,
              refresh_token: nil, refresh_token_expires_at: nil, disconnected_at: Time.current)
    end
    hand_over_conversations if hand_over
    self
  end

  def hand_over_conversations
    return unless inbox_id

    Conversation.where(account_id: account_id, inbox_id: inbox_id, status: :pending).find_each(&:bot_handoff!)
  end

  def holds_tokens?
    access_token.present? || refresh_token.present?
  end

  def shop_connected_once
    others = self.class.active.where(shop_id: shop_id)
    others = others.where.not(id: id) if persisted?
    errors.add(:shop_id, :connected_elsewhere, message: 'is connected to another account of this installation') if others.exists?
  end

  def encryption_must_be_configured
    errors.add(:base, 'encryption is not configured on this installation') unless Chatwoot.encryption_configured?
  end
end
