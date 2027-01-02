# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # Asks the store app how its side of an account's AI agent is doing and what is
    # used of the month, for the page of the AI agent and for setup, which says why
    # no agent answers (docs/app-website-account.md, section 10, part 1). The four
    # required fields alone are the question and change nothing. With `connect_agent`
    # the app connects the agent again that a person disconnected.
    #
    # Only while the app holds the account as active and nothing else is being said
    # to it (WebsiteAccountNotice.hold_to_ask): it would make or restore another
    # one. The notice is held meanwhile, so the minute's job says nothing of the
    # account either. Whatever comes of it is kept for a minute, and nobody waits
    # for a second try. Each question leaves a line in the log.
    class Question
      # Seconds. A person waits for the page.
      TIME_LIMIT = 5
      KEPT_FOR = 1.minute
      # How long the app may take to connect the agent it was asked to. The person
      # can ask again after it.
      CONNECTS_WITHIN = 10.minutes

      def initialize(account)
        @account = account
      end

      # { agent:, allowance: }, each nil when the app did not say it: what it said
      # within the last minute, or says now. Empty when it was not asked or does
      # not answer.
      def answer
        kept || ask || {}
      end

      # What it said within the last minute; nil when it was not asked then.
      def kept
        text = ::Redis::Alfred.get(key('answer'))
        JSON.parse(text, symbolize_names: true) if text
      end

      # An administrator wants the agent connected again. Raises when the app
      # cannot be asked now, or does not answer.
      def connect_again
        said = ask(connect_agent: true)
        raise Ai::Error::Busy, 'the app is being told of the account, or does not hold it' unless said
        raise Ai::Error::NotAnswered, 'the store app did not answer' if said.empty?

        ::Redis::Alfred.setex(key('connect_again'), Time.current.to_f, CONNECTS_WITHIN)
      end

      # When the app was asked to, while it may still be at it.
      def connect_asked_at
        asked = ::Redis::Alfred.get(key('connect_again'))
        Time.zone.at(asked.to_f) if asked
      end

      private

      # Nil when it cannot be asked now, and empty when it does not answer.
      def ask(**more)
        notice = WebsiteAccountNotice.hold_to_ask(@account.id) if WebsiteAccountNotices.missing_settings.empty?
        return unless notice

        begin
          reading = read(notice, more)
        ensure
          let_go(notice, reading)
        end
        said = reading.told? ? { agent: reading.agent, allowance: reading.allowance } : {}
        ::Redis::Alfred.setex(key('answer'), said.to_json, KEPT_FOR)
        said
      end

      # The notice is as it was: nothing was told. But an app that answers is back,
      # so what waits for it goes out with the job's next run, unless the app named
      # a time itself.
      def let_go(notice, reading)
        changes = { held_until: nil, updated_at: notice.updated_at }
        changes[:next_attempt_at] = [notice.next_attempt_at, Time.current].min if reading&.told? && notice.asked_to_wait_at.nil?
        notice.write(**changes)
      end

      def read(notice, more)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        reading = Reading.new(deliver(notice, more), account_id: @account.id, state: 'active')
        milliseconds = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
        Rails.logger.info("[inclamo website accounts] account #{@account.id}, #{more.any? ? 'connect the agent again' : 'a question'}: " \
                          "#{reading.code || 'answered'} (status #{reading.status || 'none'}, #{milliseconds} ms)")
        reading
      end

      def deliver(notice, more)
        body = { contract: Provisioning::CONTRACT, helpdesk_url: Provisioning.helpdesk_url, state: 'active',
                 created_at: notice.account_created_at.utc.iso8601, **more }
        Provisioning::AppRequest.new(method: :put, url: "#{WebsiteAccountNotices.app_address}/accounts/#{@account.id}", body: body.to_json,
                                     request_id: SecureRandom.uuid, time_limit: TIME_LIMIT).call
      rescue Provisioning::AppRequest::NotAnswered
        nil
      end

      def key(what)
        "inclamo:website_agent:#{@account.id}:#{what}"
      end
    end
  end
end
