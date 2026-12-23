# frozen_string_literal: true

# One commenter under one post, and the conversation that holds what they
# wrote there (capability social-comments). Made only by
# Inclamo::Comments::Mapping, which also makes the contact and the
# conversation. The conversation is empty once somebody deleted it: the next
# comment gets a new one.
class Inclamo::CommentThread < ApplicationRecord
  belongs_to :account
  belongs_to :post, class_name: 'Inclamo::CommentPost', inverse_of: :threads
  belongs_to :contact_inbox
  belongs_to :conversation, optional: true
  has_many :comments, class_name: 'Inclamo::Comment', foreign_key: :thread_id, inverse_of: :thread, dependent: :delete_all

  validates :author_id, presence: true, uniqueness: { scope: :post_id }

  delegate :comment_account, :platform, :platform_rules, to: :post

  # A deleted conversation takes what the helpdesk keeps of its comments with
  # it: their text and author, and what was answered. The rows stay, with the
  # platform's ids only, so that a poll does not open the conversation again.
  # Runs before the conversation is destroyed (Custom::Concerns::Conversation).
  def self.forget_conversation!(conversation_id)
    comments = Inclamo::Comment.where(thread_id: where(conversation_id: conversation_id).select(:id))
    ids = comments.pluck(:id)
    return if ids.empty?

    Inclamo::CommentAction.where(comment_id: ids).update_all(content: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    Inclamo::Comments::Agent::Turns.conversation_gone!(ids)
    comments.where(id: ids).update_all(text: nil, author_name: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # A deleted direct conversation takes the words of the private messages to
  # comments that were written into it, the AI agent's included. That each was
  # sent stays, so that no second one is. Runs before the conversation is destroyed.
  def self.forget_private_messages!(conversation_id)
    ids = Inclamo::CommentAction.private_messages.where(message_id: Message.where(conversation_id: conversation_id).select(:id)).pluck(:id)
    return if ids.empty?

    Inclamo::CommentAction.where(id: ids).update_all(content: nil, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    Inclamo::CommentProposal.where(comment_action_id: ids).forget_texts!
  end

  # A deleted contact takes everything of these threads with it. Their comments
  # stay as counted ones, with the platform's ids only: they are still public
  # there, and the next poll or a repeated event would bring them back as new.
  # Runs before the contact's inbox entry goes, whose foreign key deletes what is
  # left of a thread (Custom::ContactInbox, Inclamo::Erasure::ShopperDeletion).
  def self.forget!(threads)
    ids = threads.pluck(:id)
    return if ids.empty?

    comments = Inclamo::Comment.where(thread_id: ids)
    [Inclamo::CommentProposal, Inclamo::CommentTurn, Inclamo::CommentAction].each { |kept| kept.where(comment_id: comments.select(:id)).delete_all }
    # rubocop:disable Rails/SkipsModelValidations
    comments.update_all(thread_id: nil, message_id: nil, direct_message_id: nil, author_id: nil, author_name: nil, text: nil, attachment_type: nil,
                        updated_at: Time.current)
    # rubocop:enable Rails/SkipsModelValidations
    where(id: ids).delete_all
  end

  # The commenter's last comment that is still under the post: what a reply
  # answers when no other comment was chosen.
  def last_comment
    comments.received.present_on_platform.order(:written_at, :id).last
  end
end
