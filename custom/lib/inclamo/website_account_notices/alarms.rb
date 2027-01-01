# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # The operator's lines about what the store app was not told, at most one a
    # day for one reason (OperatorAlarm), with the number of accounts and the
    # ids of the first of them. Never an email, a website or a secret.
    #
    # A refusal is told of by the run that met it. What no request shows is
    # looked for once an hour: a setting that is missing, an account that has
    # waited for more than a day, and one that stopped, or whose site's address or
    # articles the app does not have, and that is in no line yet: the day had one
    # already, or the chat did not take it. No other request would meet that again.
    class Alarms
      LOOKED = 'inclamo:website_account_notices:looked'
      LOOK_EVERY = 1.hour
      WAITED = 24.hours
      IDS = 10
      # When the last line with a code was posted.
      POSTED = 'inclamo:website_account_notices:posted:%<code>s'
      # How long an account waits for its line: a day, which is how long the line
      # before it holds this one back, and the time to the next look.
      NAMED_WITHIN = 26.hours

      WAITING = 'waiting'
      NOT_SET = { 'INCLAMO_APP_URL' => 'no_app_address', 'INCLAMO_APP_PROVISIONING_SECRET' => 'no_secret' }.freeze

      NOT_TOLD = 'The store app was not told of %<accounts>s: '
      TELLS_NOTHING = 'The store app is told nothing of %<accounts>s: '
      STOPPED = 'It is not asked again before inclamo:website_accounts:retry[account id].'
      TEXTS = {
        'no_app_address' => "#{TELLS_NOTHING}INCLAMO_APP_URL is not set, or is not an HTTPS address.",
        'no_secret' => "#{TELLS_NOTHING}INCLAMO_APP_PROVISIONING_SECRET is not set, or is shorter than 32 bytes.",
        WAITING => 'The store app has not confirmed %<accounts>s for more than 24 hours.',
        'unauthorized' => "#{NOT_TOLD}it refuses the signature. INCLAMO_APP_PROVISIONING_SECRET differs on the two sides, or a clock is wrong.",
        'http_404' => "#{NOT_TOLD}it has no such address under INCLAMO_APP_URL. Its version is an older one, or its helpdesk screens are off.",
        'installation_mismatch' => "#{NOT_TOLD}it knows this installation by another address than FRONTEND_URL.",
        'website_accounts_off' => "#{NOT_TOLD}it takes no website accounts of this installation.",
        'account_active' => 'The store app held %<accounts>s as active that were deleted here. It is told of the suspension first.',
        'account_has_merchant' => "#{NOT_TOLD}another merchant of the app has them. #{STOPPED}",
        'account_mismatch' => "#{NOT_TOLD}it knows them with another creation time. #{STOPPED}",
        WebsiteAccountNotice::ERASED_THERE => "#{NOT_TOLD}it has erased them. #{STOPPED}",
        'redirect' => "#{NOT_TOLD}INCLAMO_APP_URL leads to another address, which is not followed.",
        'unreadable' => "#{NOT_TOLD}what answers at INCLAMO_APP_URL is not the app.",
        WebsiteAccountNotice::ADDRESS_REFUSED => 'The store app was told of %<accounts>s, and refused the address of the website.',
        WebsiteAccountNotice::ADDRESS_UNREADABLE => 'The store app was told of %<accounts>s, and not of the address of the website: ' \
                                                    'what the inbox has does not read as one.',
        WebsiteAccountNotice::ARTICLES_REFUSED => 'The store app was told of %<accounts>s, and refused its articles. ' \
                                                  'It keeps those it has, and is not sent these again before one changes.'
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
        codes | in_no_line
      end

      def in_no_line
        settled = WebsiteAccountNotice.stopped.or(WebsiteAccountNotice.without_address).or(WebsiteAccountNotice.without_articles)
        latest = settled.where(updated_at: NAMED_WITHIN.ago..).group(:last_code).maximum(:updated_at)
        latest.filter_map { |code, at| code if at.to_f > ::Redis::Alfred.get(posted_key(code)).to_f }
      end

      def posted_key(code)
        format(POSTED, code: code)
      end

      def waiting_long
        WebsiteAccountNotice.waiting.where(waiting_since: ...WAITED.ago)
      end

      def tell(code)
        now = Time.current.to_f
        ids = accounts_of(code)
        return if ids.empty?

        text = format(TEXTS.fetch(code, OTHER), accounts: named(ids), code: code)
        posted = OperatorAlarm.raise_once("website_account_notice:#{code}", "#{text} Installation: #{Provisioning.helpdesk_url}.")
        ::Redis::Alfred.set(posted_key(code), now, ex: NAMED_WITHIN.to_i) if posted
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
