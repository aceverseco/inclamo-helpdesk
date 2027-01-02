# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # What the operator's commands say of the website accounts and the store
    # app (custom/lib/tasks/inclamo_website_accounts.rake). The first two
    # numbers are what the app confirmed, to be compared with its own daily
    # count. Ids, states, codes and times only.
    class Status
      # The account is not one that can be started again.
      class Refused < StandardError; end

      def lines
        [
          "Confirmed by the store app as active: #{confirmed('active')}",
          "Confirmed by the store app as suspended: #{confirmed('suspended')}",
          *waiting, *stopped, *without('the address of the site', WebsiteAccountNotice.without_address),
          *without('the articles', WebsiteAccountNotice.without_articles), *missing
        ]
      end

      # Starts a stopped one again: the next run of the job tells the app.
      def retry!(account_id)
        id = Integer(account_id.to_s.strip, 10, exception: false)
        notice = WebsiteAccountNotice.find_by(account_id: id) if id
        raise Refused, "the store app is told nothing of an account #{account_id.to_s.inspect}" unless notice
        raise Refused, "account #{id} is not stopped: #{progress(notice)}" unless notice.stopped_at

        notice.update!(stopped_at: nil, attempts: 0, next_attempt_at: Time.current, asked_to_wait_at: nil, waiting_since: Time.current)
        "Account #{id} is told to the store app again, within a minute or two."
      end

      private

      def confirmed(state)
        WebsiteAccountNotice.where(confirmed_state: state).count
      end

      def waiting
        notices = WebsiteAccountNotice.waiting.order(:account_id).to_a
        # Those the job has not looked at yet, which it does within a minute.
        unseen = WebsiteAccount.where.not(account_id: WebsiteAccountNotice.select(:account_id))
        since = [*notices.map(&:waiting_since), unseen.minimum(:created_at)].compact.min
        longest = ", the longest since #{time(since)}" if since
        ["Waiting: #{notices.size + unseen.count}#{longest}", *each_of(notices) { |notice| progress(notice) }]
      end

      def stopped
        notices = WebsiteAccountNotice.stopped.order(:account_id).to_a
        ["Stopped: #{notices.size}", *each_of(notices) { |notice| "#{notice.last_code}, since #{time(notice.stopped_at)}" }]
      end

      # The app knows these accounts, and not all of what it was told of them.
      def without(what, notices)
        notices = notices.order(:account_id).to_a
        return [] if notices.empty?

        ["Without #{what}: #{notices.size}", *each_of(notices) { |notice| "#{notice.last_code}, since #{time(notice.updated_at)}" }]
      end

      def each_of(notices)
        notices.map { |notice| "  account #{notice.account_id}: #{yield(notice)}" }
      end

      # Names only: what a setting holds is nobody's to read here.
      def missing
        names = WebsiteAccountNotices.missing_settings
        names.empty? ? [] : ["The store app is told nothing: not set, or not as it has to be: #{names.join(', ')}"]
      end

      def progress(notice)
        attempts = "#{notice.attempts} #{'attempt'.pluralize(notice.attempts)}"
        "#{attempts}, #{notice.last_code || 'no answer yet'}, the next not before #{time(notice.next_at)}"
      end

      def time(value)
        value.utc.iso8601
      end
    end
  end
end
