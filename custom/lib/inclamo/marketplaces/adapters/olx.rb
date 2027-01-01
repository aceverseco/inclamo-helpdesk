# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Adapters
      # OLX (https://developer.olx.ua). There is no key: a seller signs in at
      # OLX and allows an application to act for the account. Each country is a
      # site of its own, with its own accounts and its own application, which
      # OLX approves for the installation's operator: OLX_<CODE>_CLIENT_ID and
      # OLX_<CODE>_CLIENT_SECRET. The country of a connection is in its options.
      # Here are the sign-in and what OLX's refusals mean; the rest is in Chats
      # and Replies.
      class Olx < Adapter
        include Chats
        include Replies

        COUNTRIES = {
          'ua' => { site: 'https://www.olx.ua', title: 'OLX.ua', time_zone: 'Europe/Kyiv' }
        }.freeze

        # Where the calls for an account are, beside those for its access.
        PARTNER = '/api/partner'
        # Every call needs it.
        VERSION = '2.0'
        # OLX has no right for the chats alone.
        SCOPE = 'read write v2'
        NEEDED = %w[read write].freeze
        # A refresh token lives so long. Its answer does not say it.
        RENEWAL_LIFE = 30.days
        # After too many requests OLX shuts an address out for so long, and its
        # page then has a number that OLX asks for when the block does not end.
        BLOCK = 30.minutes
        BLOCK_NUMBER = %r{Request ID:\s*([\w+/=-]{1,100})}

        # What the calls for tokens are told by: they are about the application
        # as much as about the seller.
        APPLICATION = :application
        # OLX's words for a seller's access, or a code, that is no good any more,
        SELLER_REFUSED = %w[invalid_grant invalid_token].freeze
        # and for an application that is switched off, has another secret, or was
        # not approved for all that SCOPE asks.
        APPLICATION_REFUSED = %w[invalid_client unauthorized_client invalid_scope].freeze
        NARROWER = 'insufficient_scope'

        ACCOUNT = /\A[\w-]{1,64}\z/
        TOKEN = /\A[\x21-\x7E]+\z/

        def self.key
          'olx'
        end

        def self.title(_site = nil)
          'OLX'
        end

        def self.counterpart
          :buyer
        end

        def self.credential_fields
          []
        end

        def self.feeds(_connection)
          [Feed.new(key: 'threads', seconds: 60)]
        end

        # OLX names none of these numbers; integrators report them.
        def self.rules
          Rules.new(text_limit: 4000, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                    file_types: %w[image/jpeg image/png], file_size: 10.megabytes, files_per_reply: 9, files_need_text: true,
                    automatic_texts: Rules::AUTOMATIC_TEXTS)
        end

        # OLX shuts an address out after 4500 requests in 5 minutes: 60 % of that.
        def self.requests_per_minute
          540
        end

        # Before a token has ended a renewal gives the same one again.
        def self.renew_ahead
          0
        end

        def self.oauth?
          true
        end

        def self.configured?
          countries.any?
        end

        def self.countries
          COUNTRIES.filter_map { |code, country| Country.new(code: code, title: country[:title]) if application(code) }
        end

        # What the installation is known by at OLX in a country, or nil while
        # one of the two settings is missing. It holds the secret.
        def self.application(country)
          return unless COUNTRIES.key?(country)

          id, secret = %w[ID SECRET].map { |part| ENV.fetch("OLX_#{country.upcase}_CLIENT_#{part}", '').strip.presence }
          { client_id: id, client_secret: secret } if id && secret
        end

        def authorize_url(state)
          query = { client_id: application[:client_id], response_type: 'code', scope: SCOPE, state: state, redirect_uri: return_url }
          "#{base_url}/oauth/authorize/?#{URI.encode_www_form(query)}"
        end

        def exchange(code)
          asked_at = Time.current
          granted = grant(grant_type: 'authorization_code', code: code, scope: SCOPE, redirect_uri: return_url)
          raise Error::Forbidden, 'olx gave a narrower access than was asked for' unless wide_enough?(granted['scope'])

          tokens(granted, asked_at)
        end

        # A narrower access is no failure here: its refresh token is the only one
        # that still works, and has to be kept.
        def renew
          before = credential('refresh_token')
          raise Error::Unauthorized, 'nothing is left to renew the access with' unless usable?(before)

          asked_at = Time.current
          tokens(grant(grant_type: 'refresh_token', refresh_token: before), asked_at, before)
        end

        # Whose account it is, and whether its chats can be read: OLX may have
        # approved the application without them. Of the person only the name is
        # taken; OLX tells the email and the phone too.
        def check
          user = data('/users/me')
          number = user['id'].to_s if user.is_a?(Hash)
          raise Error::InvalidResponse, 'olx did not say whose account it is' unless number.to_s.match?(ACCOUNT)
          raise Error::InvalidResponse, 'olx answered without chats' unless data('/threads', query: { limit: 1 }).is_a?(Array)

          Identity.new(external_account_id: "#{country}:#{number}", name: user['name'].to_s.squish.presence || number, expires_at: nil)
        end

        private

        def country
          connection.options.to_h['country'].to_s
        end

        # The stand-in takes the place of the whole site, the sign-in page
        # included.
        def base_url
          Marketplaces.stand_in_url(self.class.key) || COUNTRIES.dig(country, :site) || without_application
        end

        def return_url
          Marketplaces.return_url(self.class.key)
        end

        def application
          self.class.application(country) || without_application
        end

        def without_application
          raise Error::Forbidden.new('this installation has no application of olx for the country', problem: :application_refused)
        end

        # What an answer holds: OLX's reference shows it bare, its guide inside
        # `data`.
        def data(path, **)
          payload = request(:get, "#{PARTNER}#{path}", headers: headers, **).json
          payload.is_a?(Hash) && payload.key?('data') ? payload['data'] : payload
        end

        # OLX refuses a GET that names the type of a body.
        def headers
          token = credential('access_token')
          raise Error::Unauthorized, 'there is no access to this account of olx' unless usable?(token)

          { 'authorization' => "Bearer #{token}", 'accept' => 'application/json', 'version' => VERSION }
        end

        def grant(**asked)
          answer = request(:post, '/api/open/oauth/token', right: APPLICATION, body: asked.merge(application).to_json,
                                                           headers: { 'content-type' => 'application/json', 'accept' => 'application/json',
                                                                      'version' => VERSION }).json
          answer.is_a?(Hash) ? answer : raise(Error::InvalidResponse, 'olx answered without tokens')
        end

        # A renewal need not bring another refresh token than the one `before`;
        # only another one moves the time it has left.
        def tokens(granted, asked_at, before = nil)
          access = granted['access_token']
          refresh = granted['refresh_token'].presence || before
          raise Error::InvalidResponse, 'olx answered without tokens' unless usable?(access) && usable?(refresh)

          Tokens.new(credentials: { 'access_token' => access, 'refresh_token' => refresh }, expires_at: ends_at(granted['expires_in'], asked_at),
                     renewal_expires_at: refresh == before ? connection.renewal_expires_at : asked_at + RENEWAL_LIFE)
        end

        def usable?(token)
          token.is_a?(String) && token.match?(TOKEN)
        end

        # Nothing but `expires_in` tells how long a token lives. Without it the
        # token is used until OLX refuses it.
        def ends_at(seconds, asked_at)
          life = Integer(seconds.to_s, 10, exception: false)
          asked_at + life if life&.positive?
        end

        # A scope that is not named is the one that was asked for (RFC 6749, 5.1).
        def wide_enough?(scope)
          scope.blank? || (NEEDED - Array(scope).join(' ').split).empty?
        end

        # Whose fault a refusal is. Only a refusal of the seller's own access may
        # end in asking the seller to sign in again.
        def error_for(answer, right)
          return super unless answer.status.between?(400, 499)

          said = said_by(answer)
          code = said['error'] if said.is_a?(Hash)
          details = { http_status: answer.status }
          if answer.status == 403 && said.nil?
            Error::EgressBlocked.new(blocked_words(answer), retry_after: answer.retry_after || block_seconds, **details)
          elsif SELLER_REFUSED.include?(code)
            Error::Unauthorized.new("olx answered #{answer.status} #{code}", **details)
          elsif application_refused?(code, answer.status, right)
            Error::Forbidden.new('olx does not take the application', problem: :application_refused, **details)
          elsif code == NARROWER
            Error::Forbidden.new("olx answered #{answer.status} #{code}", **details)
          else
            error = super(answer, nil)
            error.instance_of?(Error::Refused) ? Error::Refused.new(error.message, reason: reason_in(said), **details) : error
          end
        end

        # A 401 to a call for tokens is about the application (RFC 6749, 5.2),
        # unless OLX names the seller's part above.
        def application_refused?(code, status, right)
          APPLICATION_REFUSED.include?(code) || (right == APPLICATION && status == 401)
        end

        # nil for an answer that is not JSON, such as the page of a block.
        def said_by(answer)
          answer.json
        rescue Error::InvalidResponse
          nil
        end

        # A refusal of a call for an account: OLX has it in `error`, or in
        # `error` inside `data`.
        def error_in(said)
          return unless said.is_a?(Hash)

          [said, said['data']].grep(Hash).filter_map { |part| part['error'] }.first
        end

        # Why OLX did not take something, in its own words, for whoever wrote it.
        # Without addresses: one of our files' opens without a sign-in.
        def reason_in(said)
          error = error_in(said)
          return unless error.is_a?(Hash)

          faults = error['validation'].is_a?(Array) ? error['validation'].grep(Hash) : []
          words = faults.filter_map { |fault| fault['detail'].presence || fault['title'].presence }.uniq.join(' ')
          (words.presence || error['detail'].presence || error['title']).to_s.gsub(%r{https?://\S+}, '').squish.first(200).presence
        end

        def blocked_words(answer)
          number = answer.body.to_s.scrub('')[BLOCK_NUMBER, 1]
          "olx shut this address out#{", Request ID #{number}" if number}"
        end

        # Shorter only in the end-to-end environment, whose tests cannot wait.
        def block_seconds
          named = ENV.fetch('INCLAMO_MARKETPLACE_OLX_PAUSE_SECONDS', '') if ENV['INCLAMO_E2E'] == '1'
          shorter = Integer(named.to_s, 10, exception: false)
          shorter&.positive? ? shorter : BLOCK.to_i
        end
      end
    end
  end
end
