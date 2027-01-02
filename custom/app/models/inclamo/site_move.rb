# frozen_string_literal: true

# The help center of its own that a website's account has, closed to strangers
# until the account opens it (Inclamo::HelpCenterDoor), and the move of its site
# into articles there (capability website-account-agent-connection). One row for
# an account, made with it, or later for an account from before.
#
# The helpdesk reads no site. Somebody asks (#ask), the store app is told of the
# wish and answers with the pages (Inclamo::Provisioning::SitePages), and
# Inclamo::SiteArticles makes articles of them. A wish is known by its moment, to
# the second.
class Inclamo::SiteMove < ApplicationRecord
  # So many in PERIOD, the one of the sign-up among them: one reader of the app
  # serves all accounts in turn.
  WISHES = 3
  PERIOD = 24.hours
  # How long an open wish holds back the next.
  ANSWER_WITHIN = 1.hour

  belongs_to :account
  belongs_to :portal, optional: true
  belongs_to :asked_by, class_name: 'User', optional: true

  def self.of(account)
    find_by(account_id: account.id) || create_or_find_by!(account: account)
  end

  # The account's own help center, made when there is none: for a new account, for
  # one from before, and for one whose person deleted it.
  def help_center
    with_lock { portal || make_help_center }
  end

  # The user wants the site moved now. False while #next_at says to wait.
  def ask(user, now = Time.current)
    with_lock do
      next false if next_at(now)

      moment = now.change(usec: 0)
      update!(asked_at: moment, asked_by: user, last_asked: [*last_asked, moment].last(WISHES), answered_at: nil)
    end
  end

  # When the site may be moved again; nil for at once.
  def next_at(now = Time.current)
    times = []
    times << (asked_at + ANSWER_WITHIN) if waiting?
    times << (last_asked.first + PERIOD) if last_asked.size == WISHES
    times.select { |time| time > now }.max
  end

  # Whether a wish waits for the app's answer.
  def waiting?
    asked_at.present? && answered_at.nil?
  end

  def of_moment?(moment)
    asked_at.present? && asked_at.to_i == moment.to_i
  end

  private

  def make_help_center
    made = Portal.create!(account: account, name: account.name, slug: "help-#{account_id}-#{SecureRandom.hex(4)}", archived: true,
                          config: { default_locale: account.locale, allowed_locales: [account.locale] })
    update!(portal: made)
    made
  end
end
