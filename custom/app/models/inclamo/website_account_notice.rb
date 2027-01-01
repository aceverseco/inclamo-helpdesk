# frozen_string_literal: true

# What the store app was told of one website account (capability
# website-account-notice): the state it confirmed and what was said with it, what
# is being said to it, and when to try again. It outlives its account and goes
# once the app confirmed that the account is erased.
#
# Its account's present state, address, articles and wish are never kept here.
# They are read from the account at each look, so there is no change that could be
# missed. What was said of the last three is known by one digest (SAID_NOW), which
# is in the columns that were made for the address alone: `confirmed_address`,
# `unread_address` and `address_again_at`.
class Inclamo::WebsiteAccountNotice < ApplicationRecord
  # How long one worker has a notice for itself: longer than its requests can
  # take. After a worker that died the notice is free again.
  HOLD = 2.minutes
  # The longest a suspension or an erasure waits because the app named a time.
  SUSPENSION_WAITS = 5.minutes
  MADE_AT_ONCE = 1000
  # The app holds nothing of the account and never will again.
  ERASED_THERE = 'account_erased'
  # Told, but the app does not have the site's address: it refused it, or what
  # the inbox has is none.
  ADDRESS_REFUSED = 'address_refused'
  ADDRESS_UNREADABLE = 'address_unreadable'
  # Told, but the app refused the articles.
  ARTICLES_REFUSED = 'articles_refused'

  # The account beside its notice, the address of its oldest website inbox, the
  # sign of its articles and the open wish to have its site moved (SiteMove).
  #
  # The sign is how many are published (those of AgentArticles.published) and the
  # sum of the moments they changed at. Every change of one moves it, also when it
  # is committed after a later one was seen. No text is read for it, as this is
  # asked of every account each minute.
  PRESENT = <<~SQL.squish.freeze
    LEFT JOIN accounts ON accounts.id = inclamo_website_account_notices.account_id
    LEFT JOIN LATERAL (
      SELECT channel_web_widgets.website_url FROM inboxes JOIN channel_web_widgets ON channel_web_widgets.id = inboxes.channel_id
      WHERE inboxes.account_id = accounts.id AND inboxes.channel_type = 'Channel::WebWidget' ORDER BY inboxes.id LIMIT 1
    ) AS site ON TRUE
    LEFT JOIN LATERAL (
      SELECT count(*) AS published, sum((extract(epoch FROM articles.updated_at) * 1000000)::bigint) AS changed
      FROM articles JOIN portals ON portals.id = articles.portal_id
      WHERE articles.account_id = accounts.id AND articles.status = #{Article.statuses.fetch('published')}
    ) AS sign ON TRUE
    LEFT JOIN inclamo_site_moves AS wish ON wish.account_id = accounts.id AND wish.answered_at IS NULL
  SQL
  STATE_NOW = "CASE WHEN accounts.id IS NULL THEN 'erased' " \
              "WHEN accounts.status = #{Account.statuses.fetch('active')} THEN 'active' ELSE 'suspended' END".freeze
  # The digest of what is said with the state: the sign of the articles, the wish
  # and the address as the inbox has it. It is what is compared, so that no address
  # is kept.
  SAID_NOW = <<~SQL.squish.freeze
    encode(sha256(convert_to(concat_ws(' ', sign.published, COALESCE(sign.changed, 0), COALESCE(extract(epoch FROM wish.asked_at)::bigint, 0),
                                       site.website_url), 'UTF8')), 'hex')
  SQL
  # What the app is told next. "Erased" only while it is sure to hold the
  # account as suspended: it confirmed that, and nothing else was said since.
  STATE_TO_SAY = <<~SQL.squish.freeze
    CASE WHEN accounts.id IS NULL AND (confirmed_state IS DISTINCT FROM 'suspended' OR sending_state <> 'erased') THEN 'suspended'
         ELSE #{STATE_NOW} END
  SQL
  # When the app is told next, at the earliest. The pause after a refusal is
  # that of the state that was refused: another one does not wait it out. A
  # time the app itself named holds for each "active", and for a suspension or
  # an erasure SUSPENSION_WAITS at most.
  NEXT_AT = <<~SQL.squish.freeze
    CASE WHEN asked_to_wait_at IS NOT NULL AND #{STATE_TO_SAY} <> 'active'
              THEN LEAST(next_attempt_at, asked_to_wait_at + INTERVAL '#{SUSPENSION_WAITS.to_i} seconds')
         WHEN asked_to_wait_at IS NULL AND #{STATE_TO_SAY} <> sending_state
              THEN LEAST(next_attempt_at, inclamo_website_account_notices.updated_at)
         ELSE next_attempt_at END
  SQL

  # Something is to be told: what was said last was not confirmed (the app may
  # have done it all the same), the account's state is another than the
  # confirmed one, or what is said with it is. What the app took no notice of is
  # said again when its time comes.
  scope :to_tell, lambda { |now = Time.current|
    joins(PRESENT).where(<<~SQL.squish, now: now)
      sending_state IS NOT NULL OR confirmed_state IS DISTINCT FROM #{STATE_NOW}
      OR (accounts.id IS NOT NULL AND #{SAID_NOW} IS DISTINCT FROM confirmed_address
          AND (#{SAID_NOW} IS DISTINCT FROM unread_address OR address_again_at <= :now))
    SQL
  }
  scope :due, ->(now = Time.current) { joins(PRESENT).where("#{NEXT_AT} <= ?", now) }
  # Nobody has it and it is not stopped. One that stopped because the app has
  # erased the account is free once the account is gone here too: the app is
  # asked once more, and then there is nothing left to tell.
  scope :free, lambda { |now = Time.current|
    where(<<~SQL.squish, erased: ERASED_THERE).where('held_until IS NULL OR held_until <= ?', now)
      stopped_at IS NULL OR (last_code = :erased AND NOT EXISTS (SELECT 1 FROM accounts WHERE accounts.id = inclamo_website_account_notices.account_id))
    SQL
  }
  scope :stopped, -> { where.not(stopped_at: nil) }
  scope :waiting, -> { where(stopped_at: nil).to_tell }
  scope :without_address, -> { where(last_code: [ADDRESS_REFUSED, ADDRESS_UNREADABLE]) }
  scope :without_articles, -> { where(last_code: ARTICLES_REFUSED) }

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

    # Since when something is to be told, whether or not the app can be asked:
    # no time when nothing is, as after a change that was undone.
    def mark_waiting(now = Time.current)
      waiting.where(waiting_since: nil).update_all(waiting_since: now) # rubocop:disable Rails/SkipsModelValidations
      where(stopped_at: nil).where.not(waiting_since: nil).where.not(id: to_tell(now)).update_all(waiting_since: nil) # rubocop:disable Rails/SkipsModelValidations
    end

    # Takes a due notice for the caller alone, by one update, so that no lock
    # is held while the app is asked. Nil when it is not due or somebody has it.
    def hold(id, now = Time.current)
      taken = free(now).where(id: due(now).where(id: id)).update_all(held_until: now + HOLD, stopped_at: nil, updated_at: now) # rubocop:disable Rails/SkipsModelValidations
      find(id) if taken == 1
    end

    # Takes the notice of an account for a question to the app about it
    # (WebsiteAccountNotices::Question), which makes or restores what the app does
    # not hold as active: only while that is what it confirmed last, and no other
    # state is to be said to it. Nil otherwise.
    def hold_to_ask(account_id, now = Time.current)
      taken = free(now).where(account_id: account_id, confirmed_state: 'active', sending_state: [nil, 'active'], stopped_at: nil)
                       .update_all(held_until: now + HOLD) # rubocop:disable Rails/SkipsModelValidations
      find_by(account_id: account_id) if taken == 1
    end

    # Forgets what the app confirmed and refused, so that it is told of every
    # account again. Answers how many there are.
    def tell_all_again(now = Time.current)
      update_all(confirmed_state: nil, confirmed_address: nil, unread_address: nil, address_again_at: nil, sending_state: nil, request_id: nil, # rubocop:disable Rails/SkipsModelValidations
                 attempts: 0, last_code: nil, next_attempt_at: now, asked_to_wait_at: nil, stopped_at: nil, waiting_since: nil, updated_at: now)
    end
  end

  # What is to be said now, read in one look: the state, the address as the
  # inbox has it and the moment of the open wish, each nil without one, and the
  # digest. The articles are read after it (AgentArticles): a change in between
  # makes another digest, and is said with the next run.
  def to_say
    present(STATE_TO_SAY, 'site.website_url', 'wish.asked_at', SAID_NOW)
  end

  def next_at
    present(NEXT_AT)
  end

  # Writes to a notice the caller holds. False when its time had run out and
  # another may have the notice: the caller then stops.
  def write(**changes)
    held.update_all(updated_at: Time.current, **changes) == 1 && reload.present? # rubocop:disable Rails/SkipsModelValidations
  end

  # Nothing is to be told, after all.
  def let_go
    write(held_until: nil, waiting_since: nil)
  end

  # The app confirmed the erasure: nothing is left to tell.
  def forget
    held.delete_all == 1
  end

  private

  def held
    self.class.where(id: id, held_until: held_until)
  end

  def present(*expressions)
    self.class.uncached { self.class.joins(PRESENT).where(id: id).pick(*expressions.map { |expression| Arel.sql(expression) }) }
  end
end
