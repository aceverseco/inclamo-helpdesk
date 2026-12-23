# frozen_string_literal: true

# What TikTok's events said last about who sees a comment (capability
# social-comments), once per TikTok's id of it. TikTok delivers an event more
# than once and in any order, so the time it gives decides which one is the
# last, in one statement of the database however the deliveries overlap.
#
# For a reply of the store it also tells whether an event, or a reading in its
# place, made it public, and since when it counts as suppressed when none did
# (Inclamo::Comments::Tiktok::SuppressedReplies).
class Inclamo::TiktokCommentState < ApplicationRecord
  PUBLIC = 'public'
  FRIENDS_ONLY = 'friends_only'
  HIDDEN = 'hidden'
  DELETED = 'deleted'
  STATES = [PUBLIC, FRIENDS_ONLY, HIDDEN, DELETED].freeze
  # Longer than TikTok tries to deliver an event, and than a reply is looked after.
  KEPT_FOR = 30.days

  # A late event of a publication counts all the same; the state is the latest's.
  LATEST = <<~SQL.squish.freeze
    state = CASE WHEN inclamo_tiktok_comment_states.changed_at > EXCLUDED.changed_at THEN inclamo_tiktok_comment_states.state ELSE EXCLUDED.state END,
    changed_at = GREATEST(inclamo_tiktok_comment_states.changed_at, EXCLUDED.changed_at),
    public_at = COALESCE(inclamo_tiktok_comment_states.public_at, EXCLUDED.public_at),
    updated_at = EXCLUDED.updated_at
  SQL

  belongs_to :comment_account, class_name: 'Inclamo::CommentAccount'

  validates :external_id, presence: true
  validates :state, inclusion: { in: STATES }, allow_nil: true

  scope :suppressed, -> { where.not(suppressed_at: nil) }

  # Writes down what an event says; answers the comment's row.
  def self.heard!(comment_account_id:, external_id:, state:, at:)
    now = Time.current
    row = { comment_account_id: comment_account_id, external_id: external_id.to_s, state: state, changed_at: at, public_at: (at if state == PUBLIC),
            created_at: now, updated_at: now }
    upsert_all([row], unique_by: :external_id, on_duplicate: Arel.sql(LATEST), record_timestamps: false) # rubocop:disable Rails/SkipsModelValidations
    find_by!(external_id: external_id.to_s)
  end

  # Whether an event of this time and state is the last one heard.
  def latest?(state, at)
    self.state == state && changed_at == at
  end

  # A reading shows a reply of the store as public or as hidden. An event may be
  # lost, so the first counts like one; the second takes that back while no event
  # was heard. A reply that is marked already is the check's (#lift!).
  def self.read!(comment_account_id:, external_id:, shown:)
    now = Time.current
    unmarked = where(external_id: external_id.to_s, suppressed_at: nil)
    # rubocop:disable Rails/SkipsModelValidations
    return unmarked.where(state: nil).where.not(public_at: nil).update_all(public_at: nil, updated_at: now) unless shown

    insert_all([{ comment_account_id: comment_account_id, external_id: external_id.to_s }], unique_by: :external_id)
    unmarked.where(public_at: nil).update_all(public_at: now, updated_at: now)
    # rubocop:enable Rails/SkipsModelValidations
  end

  # A reply of the store that no event made public. True when this call marked it.
  def self.suppress!(comment_account_id:, external_id:)
    insert_all([{ comment_account_id: comment_account_id, external_id: external_id.to_s }], unique_by: :external_id) # rubocop:disable Rails/SkipsModelValidations
    where(external_id: external_id.to_s, public_at: nil, suppressed_at: nil)
      .update_all(suppressed_at: Time.current, updated_at: Time.current).positive? # rubocop:disable Rails/SkipsModelValidations
  end

  # It is public after all. True when this call took the mark back.
  def lift!
    self.class.suppressed.where(id: id).update_all(['suppressed_at = NULL, public_at = COALESCE(public_at, :now), updated_at = :now', { now: Time.current }]).positive? # rubocop:disable Rails/SkipsModelValidations
  end
end
