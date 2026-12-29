# frozen_string_literal: true

# What the store app was told of one website account (capability
# website-account-notice): the state and the site's address it confirmed, what
# is being said to it, and when to try again. It outlives its account and goes
# once the app confirmed that the account is erased.
#
# Its account's present state and address are never kept here. They are read
# from the account at each look, so there is no change that could be missed.
class Inclamo::WebsiteAccountNotice < ApplicationRecord
  # How long one worker has a notice for itself: longer than its requests can
  # take. After a worker that died the notice is free again.
  HOLD = 2.minutes
  MADE_AT_ONCE = 1000
  # In the place of an address's digest: the account has no website inbox.
  NO_ADDRESS = 'none'

  # The account beside its notice, and the address of its oldest website inbox.
  PRESENT = <<~SQL.squish
    LEFT JOIN accounts ON accounts.id = inclamo_website_account_notices.account_id
    LEFT JOIN LATERAL (
      SELECT channel_web_widgets.website_url FROM inboxes JOIN channel_web_widgets ON channel_web_widgets.id = inboxes.channel_id
      WHERE inboxes.account_id = accounts.id AND inboxes.channel_type = 'Channel::WebWidget' ORDER BY inboxes.id LIMIT 1
    ) AS site ON TRUE
  SQL
  STATE_NOW = "CASE WHEN accounts.id IS NULL THEN 'erased' WHEN accounts.status = :active THEN 'active' ELSE 'suspended' END"
  # As digest_of makes it.
  ADDRESS_NOW = "COALESCE(encode(sha256(convert_to(site.website_url, 'UTF8')), 'hex'), '#{NO_ADDRESS}')".freeze

  # Something is to be told: what was said last was not confirmed (the app may
  # have done it all the same), the account's state is another than the
  # confirmed one, or its address is. An address the app took no notice of is
  # said again when its time comes.
  scope :to_tell, lambda { |now = Time.current|
    joins(PRESENT).where(<<~SQL.squish, active: Account.statuses[:active], now: now)
      sending_state IS NOT NULL OR confirmed_state IS DISTINCT FROM #{STATE_NOW}
      OR (accounts.id IS NOT NULL AND #{ADDRESS_NOW} IS DISTINCT FROM confirmed_address
          AND (#{ADDRESS_NOW} IS DISTINCT FROM unread_address OR address_again_at <= :now))
    SQL
  }
  scope :due, lambda { |now = Time.current|
    where(stopped_at: nil, next_attempt_at: ..now).where('held_until IS NULL OR held_until <= ?', now)
  }
  scope :stopped, -> { where.not(stopped_at: nil) }
  scope :waiting, -> { where(stopped_at: nil).to_tell }

  class << self
    # A notice for every website account without one, whenever it was made. The
    # row of the website account, written with the account, is the queue.
    def make_missing(now = Time.current)
      missing = Inclamo::WebsiteAccount.joins(:account).where.not(account_id: select(:account_id)).order(:account_id).limit(MADE_AT_ONCE)
      rows = missing.pluck(:account_id, 'accounts.created_at').map do |account_id, created_at|
        { account_id: account_id, account_created_at: created_at, next_attempt_at: now, created_at: now, updated_at: now }
      end
      insert_all(rows, unique_by: :account_id) if rows.any? # rubocop:disable Rails/SkipsModelValidations
    end

    # Since when something is to be told, whether or not the app can be asked.
    def mark_waiting(now = Time.current)
      waiting.where(waiting_since: nil).update_all(waiting_since: now) # rubocop:disable Rails/SkipsModelValidations
    end

    # Takes a due notice for the caller alone, by one update, so that no lock
    # is held while the app is asked. Nil when it is not due or somebody has it.
    def hold(id, now = Time.current)
      taken = due(now).where(id: id).update_all(held_until: now + HOLD, updated_at: now) # rubocop:disable Rails/SkipsModelValidations
      find(id) if taken == 1
    end

    # The digest of the address as the inbox has it: what is compared, so that
    # no address is kept.
    def digest_of(website_url)
      website_url ? Digest::SHA256.hexdigest(website_url) : NO_ADDRESS
    end
  end

  # Writes to a notice the caller holds. False when its time had run out and
  # another may have the notice: the caller then stops.
  def write(**changes)
    held.update_all(updated_at: Time.current, **changes) == 1 && reload.present? # rubocop:disable Rails/SkipsModelValidations
  end

  def let_go
    write(held_until: nil)
  end

  # The app confirmed the erasure: nothing is left to tell.
  def forget
    held.delete_all == 1
  end

  private

  def held
    self.class.where(id: id, held_until: held_until)
  end
end
