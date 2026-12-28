# frozen_string_literal: true

# A shop on a marketplace an account connected with a key of that platform
# (capability marketplace-connection), with the key and the API inbox that
# carries the shop's conversations. What the platform is and how it is called
# is its adapter's (Inclamo::Marketplaces); this row knows no platform.
#
# A shop is connected once on the installation: the validation below says so to
# a person, the partial unique indexes of the table hold it under concurrency.
class Inclamo::MarketplaceConnection < ApplicationRecord
  STATUSES = %w[connected refused disconnected].freeze

  belongs_to :account
  belongs_to :inbox, optional: true
  has_many :feeds, class_name: 'Inclamo::MarketplaceFeed', foreign_key: :connection_id, inverse_of: :connection, dependent: :delete_all

  # The key: a Hash of the fields the adapter asks for (`credential_fields`),
  # by their names as strings. `serialize` goes before `encrypts`. Declared
  # unconditionally: without encryption keys a save that holds a key fails
  # instead of storing plain text. The validation below turns that into a clear
  # refusal.
  serialize :credentials, coder: JSON
  encrypts :credentials

  enum :status, STATUSES.index_with(&:itself)

  # Holds a key, one the platform refused included: the shop is taken.
  scope :live, -> { where.not(status: 'disconnected') }

  before_validation :digest_key, if: -> { will_save_change_to_credentials? || will_save_change_to_platform? }

  validates :platform, presence: true
  # Only at the start: a shop stays manageable whatever this version knows.
  validates :platform, inclusion: { in: ->(_) { Inclamo::Marketplaces.keys } }, on: :create
  validates :name, presence: true
  validate :shop_connected_once, unless: :disconnected?
  validate :encryption_must_be_configured, if: -> { credentials.present? }

  def credentials=(value)
    super(Inclamo::Marketplaces.tidy_credentials(value))
  end

  # The day the key ends, as the administrator reads it in the platform's
  # cabinet. The column holds the end of that day (UTC). Takes a Date or nil.
  def credential_expires_on
    credential_expires_at&.utc&.to_date
  end

  def credential_expires_on=(date)
    self.credential_expires_at = date&.in_time_zone('UTC')&.end_of_day
  end

  # A row for each list the platform's adapter reads of the shop, due at once.
  # A list that was read before goes on from its place.
  def make_feeds_due!
    Inclamo::Marketplaces.adapter_class(platform).feeds(self).each do |feed|
      feeds.find_or_initialize_by(key: feed.key).update!(next_poll_at: Time.current, failures: 0, problem: nil)
    end
  end

  # Nothing of the key stays on the row once it is saved.
  def erase_key
    assign_attributes(credentials: nil, credential_digest: nil, credential_expires_at: nil, renewal_expires_at: nil)
  end

  # An administrator disconnected the shop: its key is erased, its inbox and
  # conversations stay. A shop already disconnected keeps its first time.
  def disconnect!
    with_lock do
      unless disconnected?
        erase_key
        update!(status: 'disconnected', problem: nil, problem_at: nil, disconnected_at: Time.current)
      end
    end
    self
  end

  # The platform no longer takes the shop's key or access: the shop stops until
  # it gets another one, and keeps its place until then. A shop somebody
  # disconnected meanwhile stays disconnected.
  def refuse!(problem = 'key_refused')
    with_lock { update!(status: 'refused', problem: problem, problem_at: Time.current) if connected? }
    self
  end

  # Where the account is at home on a platform with a site in each country;
  # nil elsewhere.
  def country
    options.to_h['country']
  end

  # Never prints the key or its digest.
  def inspect
    "#<#{self.class.name} id=#{id.inspect} account_id=#{account_id.inspect} platform=#{platform.inspect} " \
      "status=#{status.inspect} inbox_id=#{inbox_id.inspect}>"
  end

  private

  # A platform with a sign-in has no field for a key and keeps the digest its
  # connecting gave it: its tokens change, the account behind them does not.
  def digest_key
    digest = Inclamo::Marketplaces.credential_digest(platform, credentials)
    self.credential_digest = digest if digest
  end

  def shop_connected_once
    others = self.class.live.where(platform: platform).where.not(id: id)
    %i[credential_digest external_account_id].each do |column|
      next if self[column].blank? || !others.exists?(column => self[column])

      errors.add(column, :connected_elsewhere, message: 'is connected on this installation already')
    end
  end

  def encryption_must_be_configured
    errors.add(:base, :encryption_missing, message: 'encryption is not configured on this installation') unless Chatwoot.encryption_configured?
  end
end
