# frozen_string_literal: true

# One message of a marketplace dialog (capability marketplace-inbound):
#   received  filed here from the platform;
#             one without `chatwoot_message_id` is only being tried yet;
#   skipped   passed over, or left out: it is never tried again;
#   pending   a part of a reply of ours whose fate is not known yet;
#   sent      a part of a reply of ours the platform has.
# The table's unique indexes make a second filing of one message, and a second
# key of one part of a reply, fail however many workers are at it.
class Inclamo::MarketplaceMessageKey < ApplicationRecord
  KINDS = %w[received skipped pending sent].freeze
  DELIVERIES = %w[waiting passed blocked].freeze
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

  # It could not be filed yet, and will be tried again.
  def tried?
    received? && chatwoot_message_id.nil?
  end

  def passed_over?
    skipped? && reason == PASSED_OVER
  end

  def told!
    update_columns(untold: false) # rubocop:disable Rails/SkipsModelValidations
  end
end
