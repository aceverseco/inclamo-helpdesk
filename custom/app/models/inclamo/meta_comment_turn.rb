# frozen_string_literal: true

# One question to the AI service about a shopper's comments and what became of
# its answer: a draft for a person, a reply that waits for its place, or
# nothing (capabilities meta-comment-agent and meta-comment-drafts). A thread
# has one open turn at most. Whoever changes a turn holds its thread first and
# then the turn, and never waits for the row of a comment under them; only the
# action of a reply is noted by whoever sends it (Inclamo::Meta::CommentActions).
class Inclamo::MetaCommentTurn < ApplicationRecord
  ASKED_BY = %w[comment person].freeze
  CATEGORIES = [*Inclamo::Meta::Comments::CHOSEN, *Inclamo::Meta::Comments::FIXED.keys].freeze
  # Still to be answered, looked at or sent.
  OPEN = %w[asked draft waiting sending].freeze
  # Of these nothing is at Meta yet, so they can be called off.
  UNSENT = %w[asked draft waiting].freeze
  STATES = (OPEN + %w[sent rejected skipped handed stale cancelled failed unknown]).freeze

  belongs_to :thread, class_name: 'Inclamo::MetaCommentThread', inverse_of: :turns
  # The one the reply goes to.
  belongs_to :comment, class_name: 'Inclamo::MetaComment'
  belongs_to :user, optional: true
  belongs_to :action, class_name: 'Inclamo::MetaCommentAction', optional: true

  validates :asked_by, inclusion: { in: ASKED_BY }
  validates :category, inclusion: { in: CATEGORIES }, allow_nil: true
  validates :state, inclusion: { in: STATES }

  scope :open, -> { where(state: OPEN) }
  scope :unsent, -> { where(state: UNSENT) }
  # Those that still say what became of their comments: overtaken neither
  # themselves nor in a later turn for one of the same comments, which was asked
  # because a person wanted a draft or the comment had changed. A later turn for
  # a comment that came after them takes nothing back when that one goes again.
  scope :standing, lambda {
    where(<<~SQL.squish, anew: Inclamo::Meta::CommentTurns::ANEW)
      COALESCE(inclamo_meta_comment_turns.problem, '') NOT IN (:anew) AND NOT EXISTS (
        SELECT 1 FROM inclamo_meta_comment_turns later
        WHERE later.thread_id = inclamo_meta_comment_turns.thread_id AND later.id > inclamo_meta_comment_turns.id AND later.problem IN (:anew)
          AND (later.asked_by = 'person' OR inclamo_meta_comment_turns.covers @> to_jsonb(later.comment_id)))
    SQL
  }
  scope :of_account, ->(account_id) { where(thread_id: Inclamo::MetaCommentThread.where(account_id: account_id).select(:id)) }
  # Under the publication that this Inclamo::MetaPostBinding is for.
  scope :bound_by, lambda { |binding|
    setups = Inclamo::MetaCommentSource.where(binding.slice(:account_id, :network, :source_id))
    posts = Inclamo::MetaCommentPost.where(meta_comment_source_id: setups.select(:id), publication_id: binding.publication_id)
    where(thread_id: Inclamo::MetaCommentThread.where(post_id: posts.select(:id)).select(:id))
  }

  # Ends those of them that something has overtaken: called after whatever may
  # do so. Each is looked at once more before it is sent.
  def self.end_overtaken
    unsent.includes(:thread).each { |turn| turn.thread.with_lock { turn.end_if_overtaken } }
  end

  # Those whose sender was cut off, so that nobody else says how they ended.
  def self.settle_cut_off
    where(state: 'sending', updated_at: ...Inclamo::Meta::CommentActions::AT_WORK_FOR.ago).includes(:thread).each(&:settle)
  end

  def open?
    OPEN.include?(state)
  end

  def unsent?
    UNSENT.include?(state)
  end

  # Ends the turn as `state`, with the reason. False when it had ended already:
  # whoever was first is right.
  def finish(state, problem = nil)
    with_lock { open? && update!(state: state, problem: problem, due_at: nil) }
  end

  # The same when something has happened since it was asked that takes the
  # ground from under it. The caller holds the thread.
  def end_if_overtaken
    # A request remembers what it has read, and others were at work since.
    self.class.uncached do
      lock!
      ending = overtaken if unsent?
      ending ? finish(*ending) : false
    end
  end

  # Takes over what became of its reply at Meta. A reply that never got there,
  # or that Meta refused for `problem`, is a draft again: a person looks at it.
  def settle(problem = nil)
    thread.with_lock do
      self.class.uncached do
        lock!
        next unless %w[sending unknown].include?(state) && !at_work?

        now = { 'done' => 'sent', 'sending' => 'unknown', 'unknown' => 'unknown' }.fetch(action&.state, 'draft')
        update!(state: now, problem: problem, due_at: nil)
        end_if_overtaken
      end
    end
  end

  private

  def at_work?
    action&.state == 'sending' && !Inclamo::Meta::CommentActions.unknown?(action)
  end

  # What it ends as, and why; nil while it may go on.
  def overtaken
    return %w[cancelled taken_over] unless thread.ai? && thread.owner_revision == thread_revision
    return ['cancelled', comment_settled] if comment_settled
    return %w[stale binding_changed] unless thread.post.chosen_revision == binding_revision

    %w[cancelled ai_disconnected] unless Inclamo::Meta::Comments.ai_connection(thread.account_id)
  end

  # Why the comment waits for no reply any more, or nil.
  def comment_settled
    return "comment_#{comment.state}" unless comment.state == 'visible'

    'answered' if comment.answered_at
  end
end
