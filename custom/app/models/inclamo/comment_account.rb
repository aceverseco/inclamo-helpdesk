# frozen_string_literal: true

# A Facebook Page or an Instagram account whose comments the helpdesk receives
# (capability social-comments, docs/social-comments.md). A helpdesk account has
# one row for each it connected. Its comments go to one of them in the whole
# installation: the one whose token the platform confirmed as the Page's own
# (`confirmed_at`). The unique indexes hold both, whatever the application does.
#
# `inbox` is the API inbox that carries the comments, `direct_inbox` the
# Page's own inbox with its Messenger and Instagram messages. Meta's token is
# never copied here: it is read from that inbox's channel (#page).
class Inclamo::CommentAccount < ApplicationRecord
  SUBSCRIBED = 'subscribed'
  SUBSCRIPTION_REFUSED = 'refused'
  # From this many failed readings in a row on, the section says that the
  # account's comments are not being read.
  READ_FAILURES_SHOWN = 2

  belongs_to :account
  belongs_to :inbox, optional: true
  belongs_to :direct_inbox, class_name: 'Inbox', optional: true
  has_many :posts, class_name: 'Inclamo::CommentPost', inverse_of: :comment_account, dependent: :delete_all

  validates :platform, inclusion: { in: Inclamo::Comments::PLATFORMS }
  validates :external_id, presence: true, uniqueness: { scope: [:account_id, :platform] }
  validates :subscription, inclusion: { in: [SUBSCRIBED, SUBSCRIPTION_REFUSED] }, allow_nil: true

  scope :confirmed, -> { where.not(confirmed_at: nil) }
  scope :on_platform, ->(platform) { where(platform: platform.to_s) }
  # Switched on by the store, with an inbox, and not stopped by anything.
  scope :working, -> { confirmed.where(enabled: true, stopped_reason: nil).where.not(inbox_id: nil) }

  # The accounts whose comments are received now on the platform: the
  # installation's switch and its trial list count too.
  def self.receiving(platform)
    return none unless Inclamo::Comments.enabled?(platform)

    listed = Inclamo::Comments.trial_accounts
    scope = on_platform(platform).working
    listed == :all ? scope : scope.where(account_id: listed)
  end

  # Whether this account's comments are received, answered and acted on now.
  def receiving?
    enabled? && confirmed_at? && stopped_reason.blank? && inbox_id.present? && Inclamo::Comments.offered_to?(account_id, platform)
  end

  # The confirmed row of the same Page or Instagram account in another helpdesk
  # account, which has its comments then.
  def holder_elsewhere
    self.class.confirmed.where(platform: platform, external_id: external_id).where.not(id: id).first
  end

  # The platform confirmed the token. False when another helpdesk account was
  # confirmed first.
  def confirm!
    transaction(requires_new: true) do
      update!(confirmed_at: Time.current, subscription_error: nil, subscription_checked_at: nil)
    end
    true
  rescue ActiveRecord::RecordNotUnique
    reload
    false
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

  # The calls to Meta on behalf of this account.
  def client
    Inclamo::Comments::Client.for_account(self)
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
  # subscription counts from the check that found it.
  def unread_since
    return stopped_at if stopped_reason
    return read_failing_since if read_failures >= READ_FAILURES_SHOWN

    subscription_checked_at if subscription == SUBSCRIPTION_REFUSED
  end

  # Counts comment events that came while the platform was off. An account the
  # helpdesk does not know has no row to count on.
  def self.count_dropped!(platform, external_id, count = 1)
    on_platform(platform).confirmed.where(external_id: external_id.to_s)
                         .update_all(['dropped_events = dropped_events + ?, last_dropped_at = ?', count, Time.current]) # rubocop:disable Rails/SkipsModelValidations
  end
end
