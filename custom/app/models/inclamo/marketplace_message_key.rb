# frozen_string_literal: true

# One message of a marketplace dialog (capability marketplace-inbound):
#   received  filed here from the platform;
#             one without `chatwoot_message_id` is only being tried yet;
#   skipped   passed over, or left out: it is never tried again;
#   promised  a reply of ours that nobody has begun to send
#             (Inclamo::Marketplaces::Sending::Promise). It has no parts yet, and
#             is its own part 0;
#   pending   a part of a reply of ours whose fate is not known yet;
#             one with no `attempts` has not left at all;
#   sent      a part of a reply of ours the platform has.
# The parts of a reply are counted from its end (`part`): the last one is 1, so
# the first tells how many there are. `created_at` of a part is the time it left,
# as we count it, and `check_at` when somebody is to look what became of it;
# `checks` counts the looks. `known_by` says how the id of a part is known: by
# the platform's answer alone (nothing), SHOWN or GUESSED. `counted`: the dialog
# was read up to a marker that has this message (Inclamo::MarketplaceThread#read!).
# The table's unique indexes make a second filing of one message, and a second
# key of one part of a reply, fail however many workers are at it.
class Inclamo::MarketplaceMessageKey < ApplicationRecord
  KINDS = %w[received skipped promised pending sent].freeze
  DELIVERIES = %w[waiting passed blocked].freeze
  # The dialog has shown the part's id.
  SHOWN = 'shown'
  # Nobody answered for the part, and a message that looks like it gave it its id.
  GUESSED = 'guessed'
  # Why a message is `skipped` that could not be filed. The other reasons are
  # nobody's trouble: 'past', 'gone', and the mark of an erasure.
  PASSED_OVER = 'passed_over'

  belongs_to :thread, class_name: 'Inclamo::MarketplaceThread', inverse_of: :message_keys

  enum :kind, KINDS.index_with(&:itself)

  # The key is saved after its message, so this comes after all that Chatwoot
  # does once the message is saved (Inclamo::Marketplaces::Filing::Untold).
  after_commit :told!, on: [:create, :update], if: -> { untold? && saved_change_to_untold? }

  validates :external_id, presence: true, if: :received?
  validates :delivery, inclusion: { in: DELIVERIES }, allow_nil: true

  scope :tried, -> { received.where(chatwoot_message_id: nil) }
  scope :passed_over, -> { skipped.where(reason: PASSED_OVER) }
  # They say that something of the dialog was filed, or that it was erased.
  scope :of_begun, -> { where.not(chatwoot_message_id: nil).or(where(reason: Inclamo::MarketplaceThread::ERASED)) }

  # Named by its part too, for the index that has both.
  scope :of_reply, ->(message_id) { where(chatwoot_message_id: message_id).where.not(part: nil) }
  # The parts of a reply of ours, the first one first.
  scope :parts_of, ->(message_id) { of_reply(message_id).where(kind: %w[pending sent]).order(part: :desc) }
  # Not left yet.
  scope :laid_out, -> { pending.where(attempts: 0) }
  # Left, and nobody knows whether the platform took it.
  scope :uncertain, -> { pending.where(attempts: 1..) }

  # It could not be filed yet, and will be tried again.
  def tried?
    received? && chatwoot_message_id.nil?
  end

  def passed_over?
    skipped? && reason == PASSED_OVER
  end

  def uncertain?
    pending? && attempts.positive?
  end

  # Whether the message was corrected on the platform since its text was taken
  # here. `message` is what the platform shows of it now.
  def behind?(message)
    return false if chatwoot_message_id.nil? || skipped? || message.unreadable || message.edited_at.nil?

    edited_at.nil? || edited_at < message.edited_at
  end

  # The platform took the reply and has not decided yet whether to show it.
  def waiting?
    delivery == 'waiting'
  end

  def blocked?
    delivery == 'blocked'
  end

  def told!
    update_columns(untold: false) # rubocop:disable Rails/SkipsModelValidations
  end
end
