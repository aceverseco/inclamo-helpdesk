# frozen_string_literal: true

require 'securerandom'

module Inclamo
  module TiktokShop
    # Renews a connected shop's access token with its refresh token
    # (capability tiktok-shop-channel; TikTok's Authorization overview, "Get
    # Refresh Token API"). An access token lasts seven days by default; it is
    # renewed once less than MARGIN is left, so the hourly job has many
    # chances before it runs out.
    #
    # - TikTok gives a new grant: it is stored on the connection and on the
    #   account's other connections that held the same refresh token (the
    #   shops of one authorization share it).
    # - TikTok refuses the refresh token as unauthorized, or the authorization
    #   ran out: the connection stops (Inclamo::TiktokShopConnection#revoke! or
    #   #expire!): its tokens are erased, nothing is received or sent, and the
    #   settings page asks for the shop to be connected again.
    # - TikTok refuses it with another code: the documentation lists no codes
    #   of the refresh, so such a refusal stops the shop only once its access
    #   token has run out; before that it counts as a failure.
    # - TikTok does not answer: nothing changes but `last_error`; the next run
    #   tries again.
    #
    # One renewal per connection at a time (a Redis lock), since TikTok may
    # replace the refresh token with each renewal.
    module TokenRenewal
      MARGIN = 2.days
      LOCK_SECONDS = 60
      LOCK_KEY = 'INCLAMO_TIKTOK_SHOP_TOKEN::%<id>d'

      module_function

      # Connections whose access token runs out within MARGIN, or whose
      # authorization has run out.
      def due(now = Time.current)
        Inclamo::TiktokShopConnection.active.where(
          'access_token_expires_at IS NULL OR access_token_expires_at <= :soon OR refresh_token_expires_at <= :now', soon: now + MARGIN, now: now
        )
      end

      # :renewed, :stopped, :failed, :not_due or :busy. With `force`, a
      # connected shop's token is renewed whenever it runs out (for a token
      # TikTok has just refused). `refused` is the reason the connection keeps
      # when TikTok refuses the refresh token.
      def call(connection, now: Time.current, force: false, refused: 'refresh_refused')
        locked(connection) do
          connection.reload
          next :stopped if force && !connection.active?
          next :not_due unless force || due(now).exists?(id: connection.id)

          renew(connection, now, refused)
        end
      end

      def renew(connection, now, refused)
        return stop(connection, :expire!, 'authorization_expired') if connection.refresh_token.blank?
        return stop(connection, :expire!, 'authorization_expired') if connection.refresh_token_expires_at && connection.refresh_token_expires_at <= now

        previous = connection.refresh_token
        grant = Token.refresh(previous, now: now)
        sharing(connection, previous).each { |one| one.apply_grant!(grant) }
        :renewed
      rescue Error::Unauthorized => e
        report(connection, e)
        stop(connection, :revoke!, refused)
      rescue Error::Refused, Error::NotFound => e
        report(connection, e)
        access_expired?(connection, now) ? stop(connection, :revoke!, refused) : failed(connection)
      rescue Error => e
        report(connection, e)
        failed(connection)
      end

      def access_expired?(connection, now)
        connection.access_token_expires_at.present? && connection.access_token_expires_at <= now
      end

      def failed(connection)
        connection.update_columns(last_error: 'refresh_failed', updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
        :failed
      end

      # The connection itself first, then the account's other connected shops
      # of the same authorization.
      def sharing(connection, refresh_token)
        others = Inclamo::TiktokShopConnection.active.where(account_id: connection.account_id).where.not(id: connection.id).to_a
        [connection] + others.select { |one| one.refresh_token.present? && ActiveSupport::SecurityUtils.secure_compare(one.refresh_token, refresh_token) }
      end

      def stop(connection, how, reason)
        connection.public_send(how, reason)
        :stopped
      end

      def locked(connection)
        key = format(LOCK_KEY, id: connection.id)
        owner = SecureRandom.hex(8)
        return :busy unless ::Redis::Alfred.set(key, owner, nx: true, ex: LOCK_SECONDS)

        begin
          yield
        ensure
          ::Redis::Alfred.delete_if_equals(key, owner)
        end
      end

      def report(connection, error)
        Rails.logger.warn("[inclamo] the TikTok Shop token of connection #{connection.id} was not renewed: #{error.class} " \
                          "code=#{error.code.inspect} request_id=#{error.request_id.inspect}")
      end
      private_class_method :renew, :access_expired?, :failed, :sharing, :stop, :locked, :report
    end
  end
end
