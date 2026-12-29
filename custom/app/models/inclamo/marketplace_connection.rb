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
  # What may be wrong with a shop whose reading goes on, the worst first.
  TROUBLES = %w[application_refused right_missing no_answer other dialog_unreadable message_passed_over].freeze
  # A message that was passed over is named until its conversation is resolved
  # or deleted, and no longer than this.
  PASSED_OVER_SHOWN = 7.days
  # The end of a key is announced from this many days before it.
  KEY_NOTICE_DAYS = 14

  belongs_to :account
  belongs_to :inbox, optional: true
  has_many :feeds, class_name: 'Inclamo::MarketplaceFeed', foreign_key: :connection_id, inverse_of: :connection, dependent: :delete_all
  # With their message keys (thread_id, ON DELETE CASCADE).
  has_many :threads, class_name: 'Inclamo::MarketplaceThread', foreign_key: :connection_id, inverse_of: :connection, dependent: :delete_all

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
  # Those the platform may be asked about: not while the account is suspended,
  # and not by a version that does not know the platform.
  scope :readable, lambda {
    connected.where.not(inbox_id: nil).where(platform: Inclamo::Marketplaces.keys, account_id: Account.active.select(:id))
  }

  before_validation :digest_key, if: -> { will_save_change_to_credentials? || will_save_change_to_platform? }
  before_validation(on: :create) { self.key_entered_at ||= connected_at || Time.current }

  validates :platform, presence: true
  # Only at the start: a shop stays manageable whatever this version knows.
  validates :platform, inclusion: { in: ->(_) { Inclamo::Marketplaces.keys } }, on: :create
  validates :name, presence: true
  validate :shop_connected_once, unless: :disconnected?
  validate :encryption_must_be_configured, if: -> { credentials.present? }

  # The one of these problems to name, or nil where there is none.
  def self.worst(problems)
    (TROUBLES & problems).first || problems.first
  end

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

  # How many days a connected shop's key still works, by the calendar of the
  # platform, once it is time to say so; below zero when the day has passed.
  def key_ends_in_days
    return unless connected? && credential_expires_on

    zone = Inclamo::Marketplaces.adapter_class(platform)&.time_zone || 'UTC'
    days = (credential_expires_on - Time.current.in_time_zone(zone).to_date).to_i
    days if days <= KEY_NOTICE_DAYS
  end

  # A row for each list the platform's adapter reads of the shop, due at once.
  # A list that was read before goes on from its place.
  def make_feeds_due!
    Inclamo::Marketplaces.feeds(self).each do |feed|
      feeds.find_or_initialize_by(key: feed.key).update!(next_poll_at: Time.current, failures: 0, problem: nil, problem_at: nil)
    end
  end

  # A list that was not read yet when the shop was connected: this version's
  # adapter has it, or the operator has switched the platform's public texts on.
  # It begins, as every list does, where the shop was connected. The public ones
  # come to every shop at once, so their first turns are spread.
  def add_new_feeds!
    lists = Inclamo::Marketplaces.feeds(self)
    return if (lists.map(&:key) - feeds.pluck(:key)).empty?

    while_connected do
      known = feeds.pluck(:key)
      lists.reject { |feed| known.include?(feed.key) }.each do |feed|
        feeds.create!(key: feed.key, next_poll_at: feed.public ? Inclamo::Marketplaces::Pace.first_turn(feed) : Time.current)
      end
    end
  end

  # The dialogs the platform named when the key was checked. Nothing in them
  # waits to be read: they are kept because they tell whose shop it is
  # (Inclamo::Marketplaces::ShopNumber). One that is here already only gets the
  # time it was shown to this key.
  def remember_dialogs!(dialogs)
    names = %i[site kind external_id]
    rows = dialogs.uniq { |dialog| names.map { |name| dialog.public_send(name).to_s } }.map do |dialog|
      { connection_id: id, site: dialog.site.to_s, kind: dialog.kind, external_id: dialog.external_id, last_message_at: dialog.last_message_at,
        shown_at: Time.current }
    end
    return if rows.empty?

    # rubocop:disable Rails/SkipsModelValidations
    Inclamo::MarketplaceThread.upsert_all(rows, unique_by: [:connection_id, *names], update_only: :shown_at)
    # rubocop:enable Rails/SkipsModelValidations
  end

  # Nothing of the key stays on the row once it is saved.
  def erase_key
    assign_attributes(credentials: nil, credential_digest: nil, credential_expires_at: nil, renewal_expires_at: nil)
  end

  # An administrator disconnected the shop: its key is erased, its inbox and
  # conversations stay, and those the AI agent had go to the team. A shop
  # already disconnected keeps its first time.
  def disconnect!
    with_lock do
      unless disconnected?
        erase_key
        update!(status: 'disconnected', problem: nil, problem_at: nil, disconnected_at: Time.current)
        Inclamo::Marketplaces::HandOver.all!(inbox_id)
      end
    end
    self
  end

  # The platform no longer takes the shop's key or access: nothing more is
  # asked until there is another one, and reading then goes on where it stopped.
  # Meanwhile the team has the conversations of the AI agent. A shop somebody
  # disconnected, or gave another key, since this record was loaded is left as
  # it is: the refusal was not about that. A block belongs to the refusal, and is
  # left out along with it.
  def refuse!(problem = 'key_refused')
    refused_key = credential_digest
    with_lock do
      if connected? && credential_digest == refused_key
        update!(status: 'refused', problem: problem, problem_at: Time.current)
        Inclamo::Marketplaces::HandOver.all!(inbox_id)
        yield if block_given?
      end
    end
    self
  end

  # The key of this shop turned out to open another one's: what it has brought is
  # undone. With the next key every list goes on from where it stood before this
  # one, and what the platform shows from there on is seen anew. What was filed
  # stays, and so does what somebody erased or deleted, so nothing comes twice. A
  # question or review that was here before the key stays too: it only was shown to
  # this key as well. Under the shop's lock (#refuse!).
  # rubocop:disable Rails/SkipsModelValidations
  def undo_key!
    feeds.where(cursor_at_key: nil).update_all(baseline_at: nil)
    feeds.update_all('cursor = cursor_at_key')
    shown = threads.where(id: threads.shown_to_key.pluck(:id))
    brought = shown.unbegun
    brought.where.not(kind: Inclamo::Marketplaces::Values::PUBLIC_KINDS).or(brought.where(created_at: key_entered_at..)).delete_all
    shown.update_all('seen_marker = read_marker, failures = 0, read_after = NULL')
  end
  # rubocop:enable Rails/SkipsModelValidations

  # For writing down what the platform said: the row is locked, before its
  # feeds and threads, and the block is left out when the shop was stopped
  # meanwhile. Answers what the block does, or nil.
  def while_connected
    transaction do
      begin
        lock!
      rescue ActiveRecord::RecordNotFound
        next # It went with its inbox.
      end
      yield if connected? && inbox_id
    end
  end

  # Keeps what is wrong now, for the settings page, and since when. It is about
  # the chats: what is wrong with the public texts is said where those are shown.
  def note_troubles!
    while_connected do
      found = chat_feeds.in_trouble.order(:id).pluck(:problem)
      found << 'dialog_unreadable' if threads.failing.exists?
      found << 'message_passed_over' if passed_over.exists?
      worst = self.class.worst(found)
      update!(problem: worst, problem_at: worst && Time.current) unless worst == problem
    end
  end

  # The conversation to look into for a trouble that is one dialog's, or nil:
  # a dialog that could never be read has none.
  def problem_conversation
    dialogs_in_trouble.where.not(conversation_id: nil).order(:id).first&.conversation
  end

  # The key of the one site the trouble is on, and nil where it is on several or
  # on none in particular.
  def problem_site
    sites = Inclamo::Marketplaces.adapter_class(platform)&.several_sites
    return if problem.nil? || sites.blank?

    found = chat_feeds.where(problem: problem).pluck(:key) + dialogs_in_trouble.distinct.pluck(:site)
    found.uniq.one? ? (sites & found).first : nil
  end

  # Until when the platform takes no request of ours, whatever the shop
  # (Budget), or nil. It passes by itself, so it is not kept among the troubles.
  def shut_out_until
    Inclamo::Marketplaces::Budget.shut_out_until(platform) if connected?
  end

  # Where the account is at home on a platform with a site in each country;
  # nil elsewhere.
  def country
    options.to_h['country']
  end

  # The right the key of a connected shop lacks, by the adapter's name for it, or
  # nil where the adapter does not say.
  def missing_right
    return unless problem == 'right_missing'

    without_it = chat_feeds.where(problem: problem).pluck(:key)
    Inclamo::Marketplaces.adapter_class(platform)&.feeds(self)&.find { |feed| without_it.include?(feed.key) }&.right
  end

  # The rows of the lists of public texts, read now or before.
  def public_feeds
    feeds.where(key: public_lists)
  end

  # Never prints the key or its digest.
  def inspect
    "#<#{self.class.name} id=#{id.inspect} account_id=#{account_id.inspect} platform=#{platform.inspect} " \
      "status=#{status.inspect} inbox_id=#{inbox_id.inspect}>"
  end

  private

  # The dialogs a trouble is about that is not the whole shop's.
  def dialogs_in_trouble
    case problem
    when 'dialog_unreadable' then threads.failing
    when 'message_passed_over' then threads.where(id: passed_over.select(:thread_id))
    else threads.none
    end
  end

  def chat_feeds
    feeds.where.not(key: public_lists)
  end

  def public_lists
    Inclamo::Marketplaces.adapter_class(platform)&.feeds(self).to_a.select(&:public).map(&:key)
  end

  # The keys of messages that were passed over and are still worth a word. One
  # whose line stands in no conversation any more was deleted with it.
  def passed_over
    keys = Inclamo::MarketplaceMessageKey.passed_over.where(updated_at: PASSED_OVER_SHOWN.ago..)
                                         .joins(:thread).where(inclamo_marketplace_threads: { connection_id: id })
    unresolved = Conversation.where(inbox_id: inbox_id).where.not(status: :resolved)
    keys.where(inclamo_marketplace_threads: { conversation_id: unresolved.select(:id) })
        .or(keys.where(chatwoot_message_id: nil, inclamo_marketplace_threads: { conversation_id: nil }))
  end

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
