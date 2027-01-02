# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # Tells the store app of one account:
    #
    #   PUT {app address}/accounts/{account id}
    #   { "contract": 2, "helpdesk_url": "...", "state": "active", "created_at": "...", "site_url": "...",
    #     "language": "en", "move_site": null, "articles": [...] }
    #
    # The last three only of an active account: what its AI agent answers from, and
    # the wish to have its site moved into articles.
    #
    # The notice is this worker's alone while it is told. Each request says
    # what the account is at that moment. While the same state is said, the
    # request keeps its id, with a new time and signature; another state gets
    # another id. An account that is gone is said to be suspended first, and
    # erased once the app confirmed that, unless the app answers that it has
    # erased it already.
    #
    # Every request is recorded (ProvisioningEvent) and logged with the
    # account's id, the state, the outcome, the status and the duration; never
    # with a body, a signature or an address.
    class Telling
      # Seconds before each try. The last two only after a try that brought no
      # answer, or none that names a reason.
      PAUSES = [0, 1, 3].freeze
      TIME_LIMIT = 10
      # The first wait for an app that is away. Each next one is twice as long, and
      # none longer than after a refusal (Reading::LATER).
      AWAY = 1.minute
      # Between two tellings of what an app does not read.
      UNREAD_AGAIN = 1.day
      # Neither told nor refused: something went wrong on this side.
      FAILED = 'failed'

      def initialize(notice_id, app_address:)
        @notice_id = notice_id
        @app_address = app_address
      end

      # The code of what a person has to look at, or nil. Raises what went wrong
      # on this side, for the caller to log.
      def call
        @notice = WebsiteAccountNotice.hold(@notice_id)
        return unless @notice

        unless WebsiteAccountNotice.to_tell.exists?(id: @notice.id)
          # Another worker told the app between the look and the hold, or the
          # change was undone.
          @notice.let_go
          return
        end
        reading = say
        return unless reading

        reading.told? ? told(reading) : not_told(reading)
      rescue StandardError
        # Not again with the next run: what failed would fail then too.
        @notice&.write(last_code: FAILED, next_attempt_at: Reading::LATER.from_now, asked_to_wait_at: nil, held_until: nil)
        raise
      end

      private

      # What the last try came to; nil when the notice is not ours any more.
      def say
        reading = nil
        PAUSES.each do |pause|
          Kernel.sleep(pause) if pause.positive?
          reading = (ask if prepare)
          break unless reading&.try_again?
        end
        reading
      end

      # Reads what is to be said now, and writes it down before it is said:
      # from then on the app may have done it, whatever is answered.
      def prepare
        @state, website_url, wish, @said = @notice.to_say
        @site = SiteAddress.new(website_url)
        @account = Account.uncached { Account.find_by(id: @notice.account_id) }
        @fields = { **@site.field, **(@state == 'active' && @account ? of_agent(wish) : {}) }
        changes = { attempts: @notice.attempts + 1 }
        changes.update(sending_state: @state, request_id: SecureRandom.uuid) unless @notice.sending_state == @state
        @notice.write(**changes)
      end

      def ask
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        answer = begin
          Provisioning::AppRequest.new(method: :put, url: "#{@app_address}/accounts/#{@notice.account_id}", body: body,
                                       request_id: @notice.request_id, time_limit: TIME_LIMIT).call
        rescue Provisioning::AppRequest::NotAnswered
          nil
        end
        Reading.new(answer, account_id: @notice.account_id, state: @state).tap { |reading| record(reading, started) }
      end

      def of_agent(wish)
        { language: @account.locale == 'uk' ? 'uk' : 'en', move_site: wish&.utc&.iso8601, articles: AgentArticles.new(@account).texts }
      end

      def body
        { contract: Provisioning::CONTRACT, helpdesk_url: Provisioning.helpdesk_url, state: @state,
          created_at: @notice.account_created_at.utc.iso8601, **@fields }.to_json
      end

      # The record names an account that is there: the database keeps no other.
      def record(reading, started)
        ProvisioningEvent.record(outcome: reading.outcome, shop_domain: nil, request_id: @notice.request_id, account_id: @account&.id)
        milliseconds = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
        Rails.logger.info("[inclamo website accounts] account #{@notice.account_id}, #{@state}: #{reading.outcome} " \
                          "(status #{reading.status || 'none'}, #{milliseconds} ms)")
      end

      def told(reading)
        if @state == 'erased'
          @notice.forget
          return
        end
        apply_limit(reading)
        problem = problem_of(reading)
        @notice.write(confirmed_state: @state, sending_state: nil, request_id: nil, attempts: 0, last_code: problem, waiting_since: nil,
                      next_attempt_at: Time.current, asked_to_wait_at: nil, held_until: nil, **told_with_it(reading))
        problem
      end

      # What the app does not have, though it was told of the account: the
      # articles, or else the site's address; nil when it has both, or there is no
      # address.
      def problem_of(reading)
        return WebsiteAccountNotice::ARTICLES_REFUSED if reading.refused?(:articles)
        return WebsiteAccountNotice::ADDRESS_UNREADABLE if @site.unreadable?

        WebsiteAccountNotice::ADDRESS_REFUSED if reading.refused?(:site_url)
      end

      # The app is done with the rest, also with what it refused: nothing is said
      # again before something changes. An app that says nothing of a field does not
      # read it yet, so all of it is said again tomorrow.
      def told_with_it(reading)
        return { confirmed_address: @said, unread_address: nil, address_again_at: nil } if reading.read?(@fields.keys)

        { unread_address: @said, address_again_at: UNREAD_AGAIN.from_now }
      end

      def not_told(reading)
        if @account.nil? && reading.erased_there?
          @notice.forget
          return
        end
        changes = { last_code: reading.code, next_attempt_at: wait(reading).from_now, asked_to_wait_at: nil, held_until: nil }
        changes[:asked_to_wait_at] = Time.current if reading.named_time?
        changes[:stopped_at] = Time.current if reading.stopped?
        # What the app says it holds.
        changes[:confirmed_state] = 'active' if reading.suspend_first?
        @notice.write(**changes)
        reading.code if reading.alarm?
      end

      # What a person waits for, the move of a site or an article, goes out soon
      # after an app that was away for a moment is back.
      def wait(reading)
        return reading.wait unless reading.away?

        rounds = @notice.attempts / PAUSES.size
        [AWAY * (2**(rounds - 1).clamp(0, 6)), reading.wait].min
      end

      # Never what keeps an account from counting as told: it has a limit from
      # the start, and the app names it again with its next answer.
      def apply_limit(reading)
        return unless @account && reading.user_limit?
        return tell_of_limit('the app\'s limit of users does not read') unless reading.user_limit_reads?

        account = Account.uncached { Account.find_by(id: @account.id) }
        UserLimit.write!(account, reading.user_limit) if account
      rescue StandardError => e
        tell_of_limit("the app's limit of users was not written: #{e.class}")
      end

      def tell_of_limit(text)
        Rails.logger.error("[inclamo website accounts] account #{@account.id}: #{text}; the account keeps the one it has")
      end
    end
  end
end
