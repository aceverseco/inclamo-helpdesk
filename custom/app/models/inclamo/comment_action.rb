# frozen_string_literal: true

# What was done with a comment and how it ended (capability social-comments).
# The row is written before the platform is called and settled after it, so
# that a call whose answer is lost is never repeated blindly:
#
#   action = Inclamo::CommentAction.begin!(comment: comment, kind: 'hide', user: user)
#   client.hide(comment.external_id)
#   action.done!
#
# or `action.failed!(error)` with the client's error, which tells a refusal
# from an unknown outcome. Settling also writes what the action changed on the
# comment. An action left pending (the process stopped in the middle) counts
# as unknown.
class Inclamo::CommentAction < ApplicationRecord
  PUBLIC_REPLY = 'public_reply'
  PRIVATE_MESSAGE = 'private_message'
  KINDS = [PUBLIC_REPLY, PRIVATE_MESSAGE, 'hide', 'show', 'like', 'unlike', 'delete'].freeze
  OUTCOMES = %w[pending done refused unknown].freeze
  UNSETTLED = %w[pending unknown].freeze
  # An action pending for less than this belongs to a run that is still at work:
  # the client's time limits end every run sooner. An older one was left by a
  # process that stopped.
  AT_WORK_FOR = 10.minutes
  # How long after a call without an answer the platform may still be carrying
  # it out: what is not there yet proves nothing.
  OPEN_FOR = 2.minutes

  # What a finished action leaves on its comment.
  EFFECTS = {
    'hide' => { state: Inclamo::Comment::HIDDEN }, 'show' => { state: Inclamo::Comment::VISIBLE },
    'like' => { liked: true }, 'unlike' => { liked: false },
    'delete' => { state: Inclamo::Comment::DELETED_BY_STORE }
  }.freeze

  belongs_to :account
  belongs_to :comment, class_name: 'Inclamo::Comment', inverse_of: :actions
  belongs_to :user, optional: true
  belongs_to :message, optional: true

  enum :outcome, OUTCOMES.index_with(&:itself), validate: true

  validates :kind, inclusion: { in: KINDS }

  # What the AI agent had to do with the comment follows its reply.
  after_commit -> { Inclamo::Comments::Agent::Outcome.published(self) }, if: -> { persisted? && public_reply? && done? && saved_change_to_outcome? }

  scope :unsettled, -> { where(outcome: UNSETTLED) }
  scope :left_behind, -> { pending.where(updated_at: ..AT_WORK_FOR.ago) }
  scope :public_replies, -> { where(kind: PUBLIC_REPLY) }
  scope :private_messages, -> { where(kind: PRIVATE_MESSAGE) }

  # Writes the action down before the platform is called. A public reply keeps
  # one row per message: another try of the same message takes the same row. A
  # private message is refused (Inclamo::Comments::NotAllowed) when the comment
  # already has one that was sent, is on its way or has an unknown outcome; the
  # table's partial unique index holds that too.
  def self.begin!(comment:, kind:, user: nil, message: nil, content: nil, product_id: nil)
    comment.with_lock do
      raise Inclamo::Comments::NotAllowed, :private_message_sent if kind.to_s == PRIVATE_MESSAGE && comment.actions.private_messages.not_refused.exists?

      action = public_reply_of(message) if kind.to_s == PUBLIC_REPLY && message
      action ||= new(account_id: comment.account_id, comment: comment, kind: kind)
      action.update!(user: user, message: message, content: content, product_id: product_id, outcome: 'pending', error_code: nil, error_reason: nil,
                     settled_at: nil)
      comment.update!(private_message_state: 'sending', private_message_at: Time.current) if action.private_message?
      action
    end
  end

  # The action of a message the helpdesk published or is publishing.
  def self.public_reply_of(message)
    public_replies.find_by(message_id: message.id)
  end

  # A comment of the connected account was read under the post: when it is a
  # reply of ours, answers its action, settled with the platform's id; nil when
  # nobody in the helpdesk wrote it. A reply is known by the platform's id, or,
  # while its call has not been answered or after the answer was lost, by its
  # text and the comment it stands under, wherever the platform may have put it
  # (Platform#reply_places).
  def self.claim_published!(post:, external_id:, parent_external_id:, text:)
    replies = public_replies.joins(:comment).where(inclamo_comments: { post_id: post.id })
    known = replies.find_by(external_id: external_id.to_s)
    return known if known

    said = normalized(text)
    return unless said

    found = replies.unsettled.where(external_id: nil).includes(:comment).order(:id).find do |one|
      normalized(one.content) == said && one.comment.platform_rules.reply_places(one.comment).include?(parent_external_id)
    end
    found&.done!(external_id: external_id)
  end

  # A platform may change the white space of what it publishes.
  def self.normalized(text)
    text.to_s.squish.presence
  end

  def private_message?
    kind == PRIVATE_MESSAGE
  end

  def public_reply?
    kind == PUBLIC_REPLY
  end

  def unsettled?
    UNSETTLED.include?(outcome)
  end

  # Whether the platform may still be carrying out a call whose answer was lost.
  def open_yet?
    unsettled? && (settled_at || updated_at) > OPEN_FOR.ago
  end

  # The platform did it. `message` is the private message's in the direct inbox.
  def done!(external_id: nil, message: nil)
    settle('done', external_id: external_id&.to_s || self.external_id, message: message || self.message, error_code: nil, error_reason: nil)
  end

  # The platform refused, or never answered: `error` is the client's
  # (Inclamo::Comments::Error).
  def failed!(error)
    Inclamo::Comments::Agent::Stops.blocked!(comment.comment_account) if error.is_a?(Inclamo::Comments::Error::Blocked)
    settle(error.outcome_unknown? ? 'unknown' : 'refused', error_code: error.code.to_s.presence || error.class.name.demodulize.underscore,
                                                           error_reason: error.reason&.first(255))
  end

  private

  def settle(result, **attributes)
    comment.with_lock do
      update!(outcome: result, settled_at: Time.current, **attributes)
      effect = effect_on_comment
      comment.update!(effect) if effect.present?
    end
    self
  end

  def effect_on_comment
    return private_message_effect if private_message?
    return unless done?
    return { reply_external_id: external_id } if public_reply?

    EFFECTS[kind]
  end

  def private_message_effect
    return { private_message_state: outcome == 'refused' ? 'refused' : 'unknown' } unless done?

    { private_message_state: 'sent', direct_message: message }
  end
end
