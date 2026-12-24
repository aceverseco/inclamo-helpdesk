# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # Renews the access token of a connected TikTok account, which lasts a day,
      # with its refresh token: once less than MARGIN is left (TokenRefreshJob, every
      # half hour), or when TikTok has just refused it (Access).
      #
      # - TikTok gives a new grant: it is sealed in the account's authorization.
      # - TikTok no longer takes the refresh token, or it ran out: the authorization
      #   ends (Inclamo::CommentAuthorization#end!), its tokens are erased, and the
      #   section says that the account needs a new sign-in, and since when.
      # - TikTok does not answer, or its refusal may be about the app's own secret:
      #   nothing changes, and the next run tries again.
      # - The authorization ended or began anew while TikTok answered: it stays as it
      #   is, and tokens that came for one that ended are given back.
      #
      # One renewal of an authorization at a time (RedisLock): a second one with the
      # same refresh token could be refused and end a good authorization.
      module TokenRenewal
        MARGIN = 6.hours
        LOCK_SECONDS = 60
        LOCK_KEY = 'INCLAMO_TIKTOK_COMMENTS_TOKEN::%<id>d'
        # How long a call waits for the renewal another one has begun, and how often
        # it looks.
        WAIT = 15.seconds
        STEP = 0.25
        # What TikTok says of a refresh token alone ("Return codes"): it ran out, or
        # is not one. Any other refusal may be about the app's id and secret.
        ABOUT_THE_TOKEN = [40_103, 40_107].freeze

        module_function

        def due(now = Time.current)
          Inclamo::CommentAuthorization.live.where('access_token_expires_at IS NULL OR access_token_expires_at <= ?', now + MARGIN)
        end

        # :renewed, :ended, :failed, :not_due or :busy. `refused` is an access token
        # TikTok has just refused: renewed only while it is still the one in use.
        def call(authorization, now: Time.current, refused: nil)
          RedisLock.hold(format(LOCK_KEY, id: authorization.id), LOCK_SECONDS) do
            authorization.reload
            next :ended unless authorization.live?
            next :not_due unless refused ? authorization.access_token == refused : due(now).exists?(id: authorization.id)

            renew(authorization, now)
          end
        end

        # The token to go on with after TikTok refused one, or nil when the
        # authorization ended. Raises Unreachable when it could not be renewed now.
        def replacement(authorization, refused:)
          until_time = Time.current + WAIT
          loop do
            result = call(authorization, refused: refused)
            authorization.reload
            return unless authorization.live?
            return authorization.access_token if authorization.access_token != refused
            raise Error::Unreachable, 'the access token could not be renewed now' if result != :busy || Time.current > until_time

            sleep(STEP)
          end
        end

        def renew(authorization, now)
          used = authorization.refresh_token
          return ended(authorization, Inclamo::CommentAuthorization::EXPIRED, used) if authorization.refresh_token_expires_at&.<= now

          grant = Token.refresh(used, now: now)
          return :renewed if authorization.renew!(grant, used: used)
          return :not_due if authorization.live?

          give_back(authorization, grant)
          :ended
        rescue Error::Unauthorized => e
          report(authorization, e)
          return failed(authorization) unless ABOUT_THE_TOKEN.include?(e.code) || app_accepted?

          ended(authorization, Inclamo::CommentAuthorization::REVOKED, used)
        rescue Error => e
          report(authorization, e)
          failed(authorization)
        end

        # Whether TikTok takes the app's id and secret, asked with a call that needs
        # nothing else. When it cannot be told, no: a wrong setting of the
        # installation must not end every store's authorization.
        def app_accepted?
          WebhookRegistration.registered
          true
        rescue Error
          false
        end

        # A new sign-in that came meanwhile has other tokens, and goes on.
        def ended(authorization, reason, used)
          authorization.end!(reason, used: used)
          authorization.live? ? :not_due : :ended
        end

        # An administrator disconnected the account while TikTok renewed its tokens:
        # what was given back then were the ones before them.
        def give_back(authorization, grant)
          Token.revoke(grant.access_token)
        rescue Error => e
          Rails.logger.warn("[inclamo comments] the renewed TikTok token of authorization #{authorization.id} was not given back: #{e.class.name} " \
                            "code=#{e.code.inspect}")
        end

        def failed(authorization)
          authorization.update!(last_error: 'refresh_failed')
          :failed
        end

        def report(authorization, error)
          Rails.logger.warn("[inclamo comments] the TikTok token of authorization #{authorization.id} was not renewed: #{error.class.name} " \
                            "code=#{error.code.inspect} trace_id=#{error.trace_id.inspect}")
        end
        private_class_method :renew, :app_accepted?, :ended, :give_back, :failed, :report
      end
    end
  end
end
