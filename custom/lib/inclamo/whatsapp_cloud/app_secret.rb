# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The secret Meta signs a number's events with: that of the Meta app which
    # issued the number's token. Without the right one every event is refused
    # (SignedEvents), so Meta is asked before the number is saved.
    module AppSecret
      # Meta's code for a proof that was not made with the app's secret.
      INVALID_PROOF = 100
      INSTALLATION = 'installation'

      # Finds out whose secret signs for this token: the one given, or, when
      # none is, one of the installation's own Meta apps, which is then
      # returned as INSTALLATION. Raises when neither is right.
      def self.owner!(token, given)
        given = Array(given).compact_blank
        return :own if given.any? { |secret| proves?(token, secret) }
        raise SetupError, :app_secret_mismatch if given.any?
        return INSTALLATION if of_installation.any? { |secret| proves?(token, secret) }

        raise SetupError, :app_secret_required
      end

      # The secrets of the Meta apps set up for the whole installation.
      def self.of_installation
        [GlobalConfigService.load('WHATSAPP_APP_SECRET', nil), Meta.app_secret].compact_blank.uniq
      end

      # Meta signed an event of a number that has no secret of its own, so with
      # an app of the installation: nothing is missing here, and the dashboard
      # need not warn about it. For numbers connected before this was asked.
      def self.remember_installation(channel)
        return if channel.nil? || channel.provider != 'whatsapp_cloud' || Secrets.signed?(channel.provider_config)

        ::Channel::Whatsapp.where(id: channel.id)
                           .update_all(['provider_config = provider_config || ?::jsonb', { Secrets::APP_SECRET_OWNER => INSTALLATION }.to_json])
        channel.account.update_cache_key('inbox')
      end

      # Meta checks the proof before it answers anything, and refuses one made
      # with the secret of another app.
      def self.proves?(token, secret)
        Meta::Client.new(app_secret: secret).object('me', params: { fields: 'id' }, token: token)
        true
      rescue Meta::Error => e
        raise SetupError, :meta_unavailable unless e.code == INVALID_PROOF

        false
      end
      private_class_method :proves?
    end
  end
end
