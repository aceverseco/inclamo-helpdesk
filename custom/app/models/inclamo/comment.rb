# frozen_string_literal: true

# A comment under a post (capability social-comments), held once per platform
# and id however often it is delivered: the unique index makes a second
# delivery of the same comment fail to be saved, however the deliveries
# overlap.
#
# Three kinds of rows, told apart by `own` and the thread:
# - received: written by somebody else, with its thread and its message;
# - own: written by the connected account, from the helpdesk or elsewhere;
# - counted only: written before comments were turned on, first read more than a
#   day after it was written, or of a contact that was deleted. Without a
#   thread, a text or an author.
class Inclamo::Comment < ApplicationRecord
  VISIBLE = 'visible'
  HIDDEN = 'hidden'
  DELETED_BY_AUTHOR = 'deleted_by_author'
  DELETED_BY_STORE = 'deleted_by_store'
  STATES = [VISIBLE, HIDDEN, DELETED_BY_AUTHOR, DELETED_BY_STORE].freeze
  DELETED_STATES = [DELETED_BY_AUTHOR, DELETED_BY_STORE].freeze

  # A private message on its way, sent, refused (it may be tried again), or
  # without an answer from the platform (it may not).
  PRIVATE_MESSAGE_STATES = %w[sending sent refused unknown].freeze

  # Complete readings in a row that must miss a comment before it counts as deleted.
  READINGS_TO_DELETE = 2
  # A comment first read later than this after it was written opens nothing.
  FRESH_FOR = 1.day

  belongs_to :account
  belongs_to :post, class_name: 'Inclamo::CommentPost', inverse_of: :comments
  belongs_to :thread, class_name: 'Inclamo::CommentThread', inverse_of: :comments, optional: true
  belongs_to :message, optional: true
  belongs_to :direct_message, class_name: 'Message', optional: true
  has_many :actions, class_name: 'Inclamo::CommentAction', inverse_of: :comment, dependent: :delete_all
  # What the AI agent proposed for it.
  has_many :proposals, class_name: 'Inclamo::CommentProposal', inverse_of: :comment, dependent: :delete_all

  enum :state, STATES.index_with(&:itself), validate: true

  validates :platform, inclusion: { in: Inclamo::Comments::PLATFORMS }
  validates :external_id, presence: true, uniqueness: { scope: :platform }
  validates :first_read_at, presence: true
  validates :private_message_state, inclusion: { in: PRIVATE_MESSAGE_STATES }, allow_nil: true
  validates :text, :author_id, :author_name, absence: true, if: :counted_only?

  scope :received, -> { where(own: false).where.not(thread_id: nil) }
  scope :present_on_platform, -> { where.not(state: DELETED_STATES) }

  # A deleted comment takes the agent's turn and drafts with it.
  after_update_commit -> { Inclamo::Comments::Agent::Turns.comment_gone!(self) }, if: -> { saved_change_to_state? && deleted_on_platform? && !own? }

  delegate :comment_account, :platform_rules, to: :post

  # A comment is held once in the whole installation, but a post may belong to
  # two connected accounts: what acts for a store looks `within` its own account.
  def self.known(platform, external_id, within: nil)
    find_by({ platform: platform.to_s, external_id: external_id.to_s, account_id: within }.compact)
  end

  # Lets one process at a time write or miss the comment of this id. Held until
  # the transaction ends.
  def self.hold!(platform, external_id)
    key = Digest::SHA256.hexdigest("inclamo-comments:#{platform}:#{external_id}").first(15).to_i(16)
    connection.select_value("SELECT pg_advisory_xact_lock(#{key})")
  end

  # Whether a comment written and first read at these times opens a
  # conversation in an account started at `started_at`.
  def self.fresh?(written_at:, first_read_at:, started_at:)
    written_at.present? && started_at.present? && written_at >= started_at && first_read_at - written_at <= FRESH_FOR
  end

  def counted_only?
    !own? && thread_id.nil? && thread.nil?
  end

  def deleted_on_platform?
    DELETED_STATES.include?(state)
  end

  # The author deleted it: the text goes from everywhere this row holds it.
  # The message and the notes are the caller's.
  def deleted_by_author!
    update!(state: DELETED_BY_AUTHOR, text: nil, missed_readings: 0)
  end

  # Somebody deleted the comment's message in the helpdesk: its text goes from
  # the table too, and no edit brings it back into the conversation. What the AI
  # agent wrote about it goes as well: its drafts, its notes and its turn.
  def message_deleted!
    update!(text: nil, message: nil)
    Inclamo::Comments::Agent::Turns.comment_gone!(self, words_gone: true)
  end

  # A reply of the store is gone: the comment it stood under has none any more.
  def no_longer_answers!
    post.comments.where(reply_external_id: external_id).find_each { |answered| answered.update!(reply_external_id: nil) }
  end

  # A complete reading of the post that did not hold the comment. True when
  # enough of them in a row say that it is gone.
  def missed_reading!
    increment!(:missed_readings) # rubocop:disable Rails/SkipsModelValidations
    missed_readings >= READINGS_TO_DELETE
  end

  def seen_in_reading!
    update!(missed_readings: 0) unless missed_readings.zero?
  end
end
