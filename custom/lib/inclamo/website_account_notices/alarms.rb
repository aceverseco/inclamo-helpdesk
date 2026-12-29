# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # The operator's lines about what the store app was not told, at most one a
    # day for one reason (OperatorAlarm), with the number of accounts and the
    # ids of the first of them. Never an email, a website or a secret.
    #
    # A refusal is told of by the run that met it. What no request shows is
    # looked for once an hour: a setting that is missing, an account that has
    # waited for more than a day, and one that was stopped within the last day,
    # whose line the chat may not have taken.
    class Alarms
      LOOKED = 'inclamo:website_account_notices:looked'
      LOOK_EVERY = 1.hour
      WAITED = 24.hours
      IDS = 10

      WAITING = 'waiting'
      NOT_SET = { 'INCLAMO_APP_URL' => 'no_app_address', 'INCLAMO_APP_PROVISIONING_SECRET' => 'no_secret' }.freeze

      NOT_TOLD = 'The store app was not told of %<accounts>s: '
      STOPPED = 'It is not asked again before inclamo:website_accounts:retry[account id].'
      TEXTS = {
        'no_app_address' => "#{NOT_TOLD}INCLAMO_APP_URL is not set, or is not an HTTPS address.",
        'no_secret' => "#{NOT_TOLD}INCLAMO_APP_PROVISIONING_SECRET is not set, or is shorter than 32 bytes.",
        WAITING => 'The store app has not confirmed %<accounts>s for more than 24 hours.',
        'unauthorized' => "#{NOT_TOLD}it refuses the signature. INCLAMO_APP_PROVISIONING_SECRET differs on the two sides, or a clock is wrong.",
        'http_404' => "#{NOT_TOLD}it has no such address under INCLAMO_APP_URL. Its version is an older one, or its helpdesk screens are off.",
        'installation_mismatch' => "#{NOT_TOLD}it knows this installation by another address than FRONTEND_URL.",
        'website_accounts_off' => "#{NOT_TOLD}it takes no website accounts of this installation.",
        'account_active' => 'The store app held %<accounts>s as active that were deleted here. It is told of the suspension first.',
        'account_has_merchant' => "#{NOT_TOLD}another merchant of the app has them. #{STOPPED}",
        'account_mismatch' => "#{NOT_TOLD}it knows them with another creation time. #{STOPPED}",
        'account_erased' => "#{NOT_TOLD}it has erased them. #{STOPPED}",
        'redirect' => "#{NOT_TOLD}INCLAMO_APP_URL leads to another address, which is not followed.",
        'unreadable' => "#{NOT_TOLD}what answers at INCLAMO_APP_URL is not the app.",
        Reading::ADDRESS_REFUSED => 'The store app was told of %<accounts>s, and refused the address of the website.'
      }.freeze
      OTHER = "#{NOT_TOLD}it answered %<code>s.".freeze

      # `codes`: what the requests of this run met.
      def call(codes)
        codes |= standing if look?
        codes.each { |code| tell(code) }
      end

      private

      def look?
        ::Redis::Alfred.set(LOOKED, Time.current.to_i, nx: true, ex: LOOK_EVERY.to_i).present?
      end

      def standing
        codes = WebsiteAccount.exists? ? NOT_SET.fetch_values(*WebsiteAccountNotices.missing_settings) : []
        codes << WAITING if waiting_long.exists?
        codes | WebsiteAccountNotice.where('stopped_at > ?', 1.day.ago).distinct.pluck(:last_code)
      end

      def waiting_long
        WebsiteAccountNotice.waiting.where(waiting_since: ...WAITED.ago)
      end

      def tell(code)
        ids = accounts_of(code)
        return if ids.empty?

        text = format(TEXTS.fetch(code, OTHER), accounts: named(ids), code: code)
        OperatorAlarm.raise_once("website_account_notice:#{code}", "#{text} Installation: #{Provisioning.helpdesk_url}.")
      end

      def accounts_of(code)
        accounts = if NOT_SET.value?(code)
                     WebsiteAccount
                   elsif code == WAITING
                     waiting_long
                   else
                     WebsiteAccountNotice.where(last_code: code)
                   end
        accounts.order(:account_id).pluck(:account_id)
      end

      # "3 website accounts (12, 14, 19)"
      def named(ids)
        more = ', ...' if ids.size > IDS
        "#{ids.size} website #{'account'.pluralize(ids.size)} (#{ids.first(IDS).join(', ')}#{more})"
      end
    end
  end
end
