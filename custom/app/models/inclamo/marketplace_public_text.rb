# frozen_string_literal: true

# One text everybody reads on a marketplace (capability
# rozetka-questions-and-reviews): a buyer's question or review, what somebody
# wrote under it, or an answer of the shop, whoever gave it. Its entry is a
# Inclamo::MarketplaceThread of the kind `question` or `review`. The states:
#   sending    an answer of ours is on its way;
#   unknown    the platform did not say whether it took it;
#   in_review  the platform has not let buyers see it yet;
#   published  everybody reads it;
#   blocked    the platform did not let it through;
#   refused    it never got there.
# `reason` of a blocked or refused one is a code of ours (REASONS) or the platform's
# own words. An answer that is in review keeps there how the platform's list has
# treated it: UNLISTED until the list has shown it, MISSED when the last reading
# did not show it any more.
#
# The table's unique indexes keep a text of the platform, and one press of the
# button, from being here twice, however many are at it.
class Inclamo::MarketplacePublicText < ApplicationRecord
  AUTHORS = %w[buyer shop].freeze
  STATES = %w[sending unknown in_review published blocked refused].freeze
  # They say nothing of what buyers can read.
  NOT_THERE = %w[blocked refused].freeze
  # Nobody knows yet whether these have left.
  UNCONFIRMED = %w[sending unknown].freeze
  # What of a review can stand in the place of a text.
  WORDS = %w[advantages shortcomings].freeze
  UNLISTED = 'unlisted'
  MISSED = 'missed'
  # Not found in the list for so long that it is not coming; the platform turned it
  # down at once; the platform does not show the text, or its entry, any more.
  REASONS = [NOT_ARRIVED = 'not_arrived', TURNED_DOWN = 'turned_down', GONE = 'gone'].freeze

  belongs_to :thread, class_name: 'Inclamo::MarketplaceThread', inverse_of: :public_texts
  belongs_to :user, optional: true

  enum :state, STATES.index_with(&:itself)

  validates :author, inclusion: { in: AUTHORS }

  scope :of_buyers, -> { where(author: 'buyer') }
  scope :kept, -> { where(erased_at: nil) }
  # Those that cannot be read anew from the platform: the mark of an erased text,
  # and an answer that was given here (#ours?).
  scope :marked, -> { where.not(erased_at: nil).or(where.not(operation_id: nil)) }
  # A review may have only what is good and what is bad, and no text.
  scope :with_words, lambda {
    where("(NULLIF(#{table_name}.text, '') IS NOT NULL OR jsonb_exists_any(#{table_name}.details, array[:words]))", words: WORDS)
  }
  # What a buyer said that everybody can read, and so may wait for an answer.
  scope :asking, -> { of_buyers.published.kept.with_words }
  # In the order they were written.
  scope :in_order, -> { order(:written_at, :id) }

  def shop?
    author == 'shop'
  end

  # As the scope of the same name has it.
  def asking?
    !shop? && published? && !erased? && (text.present? || details.keys.intersect?(WORDS))
  end

  def unconfirmed?
    UNCONFIRMED.include?(state)
  end

  # For whoever looks, an answer that is on its way is one nobody knows of yet.
  def shown_state
    unconfirmed? ? 'unknown' : state
  end

  # An answer the platform turned down at once was nowhere, and whoever pressed the
  # button was told.
  def turned_down?
    refused? && reason == TURNED_DOWN
  end

  # Written here, and not in the platform's cabinet.
  def ours?
    operation_id.present?
  end

  def erased?
    erased_at.present?
  end

  # The platform has shown the entry without this answer of the shop. Once may be
  # chance, and one that was just given may not be in the list yet
  # (Inclamo::Marketplaces::PublicChecks::SURE).
  def missed!
    return if reason == UNLISTED && checks < Inclamo::Marketplaces::PublicChecks::SURE

    reason == MISSED ? update!(state: 'blocked', reason: GONE, check_at: nil) : update!(reason: MISSED)
  end

  # Never prints what somebody wrote, nor who.
  def inspect
    "#<#{self.class.name} id=#{id.inspect} thread_id=#{thread_id.inspect} author=#{author.inspect} state=#{state.inspect}>"
  end
end
