# frozen_string_literal: true

# The comments of one Facebook Page or Instagram account that an administrator
# set up (capability meta-comment-access): what happens to each kind of comment,
# and since when they are taken in. No row means that they are off. The row
# goes with the inbox, so a Page connected anew is set up anew.
class Inclamo::MetaCommentSource < ApplicationRecord
  NETWORKS = %w[facebook instagram].freeze
  SUBSCRIPTION_STATUSES = %w[pending active failed].freeze
  CHECKED_EVERY = 1.day

  belongs_to :account
  belongs_to :inbox
  belongs_to :activated_by, class_name: 'User', optional: true
  with_options foreign_key: :meta_comment_source_id, inverse_of: :source, dependent: :delete_all do
    has_many :posts, class_name: 'Inclamo::MetaCommentPost'
    has_many :threads, class_name: 'Inclamo::MetaCommentThread'
    has_many :comments, class_name: 'Inclamo::MetaComment'
  end

  # Nothing older is ever taken in, so nothing moves it.
  attr_readonly :activated_at

  validates :network, inclusion: { in: NETWORKS }
  validates :source_id, :activated_at, presence: true
  validates :subscription_status, inclusion: { in: SUBSCRIPTION_STATUSES }
  validates :no_answer, inclusion: { in: Inclamo::Meta::Comments::NO_ANSWER }
  # What was written before there was one more kind of comment stays as it is.
  validate :known_modes, if: -> { new_record? || modes_changed? }

  # Those of the inboxes of a Page, whichever accounts connected it: the
  # Page's own and those of the Instagram accounts linked to it.
  scope :of_page, lambda { |page_id|
    pages = Channel::FacebookPage.where(page_id: page_id)
    where(inbox_id: Inbox.where(channel_type: 'Channel::FacebookPage', channel_id: pages.select(:id)).select(:id))
  }

  # Records that `source` (Inclamo::Meta::Source) starts now. Nil when it was
  # set up already, by whoever was first.
  def self.start(account, source, modes:, user:, no_answer: 'staff')
    transaction(requires_new: true) do
      create!(account: account, inbox: source.inbox, network: source.network, source_id: source.external_id,
              modes: modes, no_answer: no_answer, activated_at: Time.current, activated_by: user)
    end
  rescue ActiveRecord::RecordNotUnique
    nil
  end

  # As Inclamo::Meta::Source#id.
  def source
    "#{network}:#{source_id}"
  end

  # What happens to every kind of comment now. Of the row only the two choices
  # count: one that is older than a kind nobody chooses for does not name it.
  def every_mode
    Inclamo::Meta::Comments.modes(modes.slice(*Inclamo::Meta::Comments::CHOSEN))
  end

  # Whether comments are to come in: the operator may stop offering them to
  # the account, which keeps what was set up.
  def wanted?
    Inclamo::Meta::Comments.receiver_ready? && Inclamo::Meta::Comments.offered_to?(account_id)
  end

  # Whether the subscription at Meta has to be looked at.
  def subscription_due?
    return true if subscription_checked_at.nil?
    return subscription_status != 'pending' unless wanted?

    subscription_status != 'active' || subscription_checked_at < CHECKED_EVERY.ago
  end

  private

  def known_modes
    chosen = modes.slice(*Inclamo::Meta::Comments::CHOSEN) if modes.is_a?(Hash)
    errors.add(:modes, 'must say what happens to every kind of comment') if chosen.nil? || Inclamo::Meta::Comments.modes(chosen) != modes
  end
end
