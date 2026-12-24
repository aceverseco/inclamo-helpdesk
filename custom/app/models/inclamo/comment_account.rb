# frozen_string_literal: true

# A Facebook Page, an Instagram or a TikTok account whose comments the helpdesk receives
# (capability social-comments, docs/social-comments.md). A helpdesk account has
# one row for each. A Page's or an Instagram account's is made once an
# administrator set its comments up (#setup). Comments go to one row in the whole
# installation, the one with `confirmed_at`: of the accounts that set the same Page
# up the first, or the one TikTok's authorization names. The unique indexes hold
# both, whatever the application does.
#
# `inbox` is the API inbox that carries the comments, `direct_inbox` the
# Page's own inbox with its Messenger and Instagram messages. Meta's token is
# never copied here: it is read from that inbox's channel (#page). A TikTok
# account has no such inbox: its tokens are its `authorization`'s.
class Inclamo::CommentAccount < ApplicationRecord
  SUBSCRIBED = 'subscribed'
  SUBSCRIPTION_REFUSED = 'refused'
  # From this many failed readings in a row on, the section says that the
  # account's comments are not being read.
  READ_FAILURES_SHOWN = 2
  # Where the AI agent's public reply sends a buyer to, on a platform without
  # private messages: the basket on the video, or Shop in the profile. Empty until
  # an administrator says which of them the store has.
  WHERE_TO_BUY = %w[basket shop].freeze

  belongs_to :account
  belongs_to :inbox, optional: true
  belongs_to :direct_inbox, class_name: 'Inbox', optional: true
  has_one :authorization, class_name: 'Inclamo::CommentAuthorization', inverse_of: :comment_account, dependent: :delete
  has_many :posts, class_name: 'Inclamo::CommentPost', inverse_of: :comment_account, dependent: :delete_all

  validates :platform, inclusion: { in: Inclamo::Comments::PLATFORMS }
  validates :external_id, presence: true, uniqueness: { scope: [:account_id, :platform] }
  validates :subscription, inclusion: { in: [SUBSCRIBED, SUBSCRIPTION_REFUSED] }, allow_nil: true
  validates :where_to_buy, inclusion: { in: WHERE_TO_BUY }, allow_nil: true

  scope :confirmed, -> { where.not(confirmed_at: nil) }
  scope :on_platform, ->(platform) { where(platform: platform.to_s) }
  # Switched on by the store, with an inbox, and not stopped by anything.
  scope :working, -> { confirmed.where(enabled: true, stopped_reason: nil).where.not(inbox_id: nil) }

  # A new comments inbox goes to the AI agent while the store's switch is on.
  after_commit :give_inbox_to_agent, on: %i[create update], if: -> { saved_change_to_inbox_id? && inbox_id }

  # The accounts whose comments are received now on the platform: the
  # installation's switch and its list count too, and that the store did not
  # remove the app, which suspends its account.
  def self.receiving(platform)
    return none unless Inclamo::Comments.enabled?(platform)

    listed = Inclamo::Comments.accounts_of(platform)
    scope = on_platform(platform).working.where(account_id: Account.active.select(:id))
    listed == :all ? scope : scope.where(account_id: listed)
  end

  # Whether this account's comments are received, answered and acted on now.
  def receiving?
    enabled? && confirmed_at? && stopped_reason.blank? && inbox_id.present? && offered?
  end

  # Whether the store may have this platform's comments at all now.
  def offered?
    account.active? && Inclamo::Comments.offered_to?(account_id, platform)
  end

  # The confirmed row of the same Page or Instagram account in another helpdesk
  # account, which has its comments then.
  def holder_elsewhere
    self.class.confirmed.where(platform: platform, external_id: external_id).where.not(id: id).first
  end

  # Makes this the row that receives. False when another helpdesk account's is.
  def confirm!
    transaction(requires_new: true) { update!(confirmed_at: Time.current) }
    true
  rescue ActiveRecord::RecordNotUnique
    reload
    false
  end

  # What an administrator set up for this Page or Instagram account
  # (Inclamo::MetaCommentSource), or nil.
  def setup
    return if platform == Inclamo::Comments::TIKTOK

    Inclamo::MetaCommentSource.find_by(account_id: account_id, network: platform, source_id: external_id)
  end

  # What the platform allows (Inclamo::Comments::Platform).
  def platform_rules
    Inclamo::Comments::Platform.for(platform)
  end

  # Chatwoot's Facebook Page channel with the Page's token, or nil once its
  # inbox is gone.
  def page
    channel = direct_inbox&.channel
    channel if channel.is_a?(Channel::FacebookPage)
  end

  # Whether the platform can be called for this account.
  def connected?
    platform == Inclamo::Comments::TIKTOK ? authorization.present? && authorization.live? : page.present?
  end

  # The platform's calls on behalf of this account.
  def client(**)
    Inclamo::Comments::Client.for_account(self, **)
  end

  # --- reading ------------------------------------------------------------

  def read_succeeded!(at: Time.current)
    update!(comments_read_at: at, read_failures: 0, read_failing_since: nil, read_error: nil)
  end

  # `code` is a short code of ours or the platform's, never its text.
  def read_failed!(code, at: Time.current)
    with_lock do
      update!(read_failures: read_failures + 1, read_failing_since: read_failing_since || at, read_error: code.to_s.first(100))
    end
  end

  # Since when this account's comments are not being read, or nil. A refused
  # subscription of TikTok's counts from the check that found it; a Page's is on
  # its setup, and its comments are read without it.
  def unread_since
    return stopped_at if stopped_reason
    return read_failing_since if read_failures >= READ_FAILURES_SHOWN

    subscription_checked_at if subscription == SUBSCRIPTION_REFUSED
  end

  def give_inbox_to_agent
    Inclamo::Comments::Agent::SyncInboxesJob.perform_later(account_id) if Inclamo::Comments::Agent.on?(account_id)
  end
  private :give_inbox_to_agent

  # Counts comment events that came while the platform was off. An account the
  # helpdesk does not know has no row to count on.
  def self.count_dropped!(platform, external_id, count = 1)
    on_platform(platform).confirmed.where(external_id: external_id.to_s)
                         .update_all(['dropped_events = dropped_events + ?, last_dropped_at = ?', count, Time.current]) # rubocop:disable Rails/SkipsModelValidations
  end
end
