# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # Tells the store app of one account:
    #
    #   PUT {app address}/accounts/{account id}
    #   { "contract": 2, "helpdesk_url": "...", "state": "active", "created_at": "...", "site_url": "..." }
    #
    # The notice is this worker's alone while it is told. Each request says
    # what the account is at that moment. While the same state is said, the
    # request keeps its id, with a new time and signature; another state gets
    # another id. An account that is gone is said to be suspended first, and
    # erased once the app confirmed that.
    #
    # Every request is recorded (ProvisioningEvent) and logged with the
    # account's id, the state, the outcome, the status and the duration; never
    # with a body, a signature or an address.
    class Telling
      # Seconds before each try. The last two only after a try that brought no
      # answer, or none that names a reason.
      PAUSES = [0, 1, 3].freeze
      TIME_LIMIT = 10
      # Between two tellings of an address to an app that does not read it.
      ADDRESS_AGAIN = 1.day

      def initialize(notice_id, app_address:)
        @notice_id = notice_id
        @app_address = app_address
      end

      # The code of what a person has to look at, or nil.
      def call
        @notice = WebsiteAccountNotice.hold(@notice_id)
        return unless @notice

        unless WebsiteAccountNotice.to_tell.exists?(id: @notice.id)
          # Another worker told the app between the look and the hold.
          @notice.let_go
          return
        end
        reading = say
        return unless reading

        reading.told? ? told(reading) : not_told(reading)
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
        Account.uncached do
          @account = Account.find_by(id: @notice.account_id)
          @site_url, @address = WebsiteAccountNotices.site_of(@account)
        end
        @state = state_to_say
        changes = { attempts: @notice.attempts + 1 }
        changes.update(sending_state: @state, request_id: SecureRandom.uuid) unless @notice.sending_state == @state
        @notice.write(**changes)
      end

      # "Erased" only while the app is sure to hold the account as suspended:
      # it confirmed that, and was not told since that the account is active.
      def state_to_say
        return @account.active? ? 'active' : 'suspended' if @account

        @notice.confirmed_state == 'suspended' && @notice.sending_state != 'active' ? 'erased' : 'suspended'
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

      def body
        { contract: Provisioning::CONTRACT, helpdesk_url: Provisioning.helpdesk_url, state: @state,
          created_at: @notice.account_created_at.utc.iso8601, site_url: @site_url }.to_json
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
        refused = Reading::ADDRESS_REFUSED if reading.address_refused?
        @notice.write(confirmed_state: @state, sending_state: nil, request_id: nil, attempts: 0, last_code: refused, waiting_since: nil,
                      next_attempt_at: Time.current, held_until: nil, **told_of_address(reading))
        refused
      end

      # The app is done with the address, also when it refused it: it is not
      # said again before it changes. An app that says nothing of it does not
      # read addresses yet, so this one is said again tomorrow.
      def told_of_address(reading)
        return { confirmed_address: @address, unread_address: nil, address_again_at: nil } if reading.address_read?

        { unread_address: @address, address_again_at: ADDRESS_AGAIN.from_now }
      end

      def not_told(reading)
        changes = { last_code: reading.code, next_attempt_at: reading.wait.from_now, held_until: nil }
        changes[:stopped_at] = Time.current if reading.stopped?
        # What the app says it holds.
        changes[:confirmed_state] = 'active' if reading.suspend_first?
        @notice.write(**changes)
        reading.code if reading.alarm?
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
