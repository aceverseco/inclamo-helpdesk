# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # What the callback does once the state is good (capability social-comments):
      # the authorization code is exchanged once for tokens, and the TikTok account
      # they belong to becomes an account of comments with an inbox of its own, whose
      # members are the administrators until one of them chooses others.
      #
      # - A TikTok account belongs to one store of the installation. Connected in a
      #   second one, nothing is made or changed there, as for a Page. It is free
      #   again once the first store deletes its inbox of comments.
      # - The same store connects it again: the row and the inbox go on, and comments
      #   written while only a sign-in was missing still open conversations.
      # - An owner who did not allow everything the section needs is told so, and
      #   nothing is made.
      class Connect
        # outcome: connected, connected_elsewhere, permissions_missing,
        # authorization_failed (TikTok refused the code), tiktok_unavailable or
        # encryption_not_configured.
        Result = Struct.new(:outcome, :comment_account, keyword_init: true)

        def self.call(...)
          new(...).call
        end

        def initialize(account:, auth_code:)
          @account = account
          @auth_code = auth_code
        end

        def call
          return result('encryption_not_configured') unless Chatwoot.encryption_configured?

          @grant = Token.exchange(@auth_code)
          raise Error::InvalidResponse, 'TikTok gave no usable id' unless @grant.open_id.match?(Client::ID_FORMAT)
          return result('permissions_missing') if (NEEDED_SCOPES - @grant.scopes).any?

          record = claim
          record ? start(record) : result('connected_elsewhere')
        rescue Error => e
          Receiving.log(:warn, "a TikTok authorization for account #{@account.id} failed: #{e.class.name} code=#{e.code.inspect} trace_id=#{e.trace_id.inspect}")
          result(e.is_a?(Error::Unauthorized) || e.is_a?(Error::Refused) ? 'authorization_failed' : 'tiktok_unavailable')
        end

        private

        # The account's row with the new authorization, or nil when it is another store's.
        # Only the owner can authorize the app, so the row is confirmed as it is made
        # (Inclamo::CommentAccount).
        def claim
          name = profile_name
          Inclamo::CommentAccount.transaction do
            record = find || Inclamo::CommentAccount.create!(account: @account, platform: TIKTOK, external_id: @grant.open_id, name: name, confirmed_at: Time.current)
            next if record.account_id != @account.id

            (record.authorization || record.build_authorization).begin!(@grant)
            record.update!(name: name || record.name)
            record
          end
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
          # Another callback made the row at the same moment.
          raise unless find && !@again

          @again = true
          retry
        end

        def find
          Inclamo::CommentAccount.confirmed.find_by(platform: TIKTOK, external_id: @grant.open_id)
        end

        # Its inbox is made and its posts are read. One the store had turned off is
        # turned on, a new start.
        def start(record)
          record.enabled? ? Connections.recheck(record) : Connections.recheck(Connections.switch(record, true))
          WebhookJob.perform_later
          result('connected', record)
        end

        # The account's name on TikTok, the one after the @. The connection does not
        # wait for it.
        def profile_name
          profile = Api.get('business/get', query: { business_id: @grant.open_id, fields: %w[username display_name] }, access_token: @grant.access_token)
          (profile['username'].presence || profile['display_name'].presence || 'TikTok').to_s.first(255)
        rescue Error
          find ? nil : 'TikTok'
        end

        def result(outcome, record = nil)
          Result.new(outcome: outcome, comment_account: record)
        end
      end
    end
  end
end
