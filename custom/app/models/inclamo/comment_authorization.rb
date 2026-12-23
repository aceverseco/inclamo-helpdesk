# frozen_string_literal: true

# The authorization of a TikTok account's owner for the installation's app
# (capability social-comments), with its sealed tokens: one per account of
# comments (Inclamo::CommentAccount). Facebook and Instagram have none: their
# token is the Page's, which Chatwoot keeps.
#
# It is live while it holds tokens. When it ends, by an administrator or by
# TikTok, the tokens are erased and the row says why and when; a new sign-in
# begins it again. Every change is made under the row's lock, so a renewal that
# was on its way writes nothing into an authorization that ended or was begun
# anew meanwhile.
class Inclamo::CommentAuthorization < ApplicationRecord
  # Why it ended, and why the account of comments then stopped (Connections).
  DISCONNECTED = 'disconnected' # an administrator took it back here
  REVOKED = 'authorization_revoked' # TikTok no longer takes it
  EXPIRED = 'authorization_expired' # its year ran out
  ENDINGS = [DISCONNECTED, REVOKED, EXPIRED].freeze
  # A new sign-in takes these away.
  SIGN_IN_HELPS = [REVOKED, EXPIRED].freeze

  NO_TOKENS = { access_token: nil, access_token_expires_at: nil, refresh_token: nil, refresh_token_expires_at: nil }.freeze

  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount', inverse_of: :authorization

  # Declared unconditionally: without encryption keys a save that holds a token
  # fails instead of storing plain text. The validation below turns that into a
  # clear refusal.
  encrypts :access_token
  encrypts :refresh_token

  validates :ended_reason, inclusion: { in: ENDINGS }, allow_nil: true
  validate :encryption_must_be_configured, if: :live?

  scope :live, -> { where(ended_at: nil).where.not(access_token: nil) }

  def live?
    ended_at.nil? && access_token.present?
  end

  # The owner has just authorized the app. grant: Inclamo::Comments::Tiktok::Token::Grant.
  def begin!(grant)
    return save_grant!(grant, ended_reason: nil, ended_at: nil) if new_record?

    with_lock { save_grant!(grant, ended_reason: nil, ended_at: nil) }
  end

  # TikTok renewed the tokens with the refresh token `used`. False when that one
  # is no longer the authorization's: it ended, or a new sign-in began it again.
  def renew!(grant, used:)
    with_lock do
      next false unless live? && refresh_token == used

      save_grant!(grant)
      true
    end
  end

  # The tokens are erased at once, and the account of comments stops. With `used`,
  # the refresh token whose end this is, only while it is still the authorization's.
  def end!(reason, used: nil)
    ended = with_lock do
      next false if used && refresh_token != used

      update!(**NO_TOKENS, ended_reason: reason, ended_at: ended_at || Time.current, last_error: nil, webhook_since: nil)
    end
    Inclamo::Comments::Connections.sync_record(comment_account) if ended
  end

  # Never prints the tokens.
  def inspect
    "#<#{self.class.name} id=#{id.inspect} comment_account_id=#{comment_account_id.inspect} live=#{live?} ended_reason=#{ended_reason.inspect}>"
  end

  private

  def save_grant!(grant, **more)
    update!(access_token: grant.access_token, access_token_expires_at: grant.access_token_expires_at, refresh_token: grant.refresh_token,
            refresh_token_expires_at: grant.refresh_token_expires_at, scopes: grant.scopes.presence || scopes, last_error: nil, **more)
  end

  def encryption_must_be_configured
    errors.add(:base, 'encryption is not configured on this installation') unless Chatwoot.encryption_configured?
  end
end
