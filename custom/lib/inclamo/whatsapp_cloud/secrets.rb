# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Which keys of a WhatsApp channel's `provider_config` are secrets: the
    # token Meta gave, the secret of the Meta app that issued it (under any of
    # the names Chatwoot reads it by) and the number's two-step PIN.
    # They are written once and never leave the server.
    module Secrets
      APP_SECRET_KEYS = %w[app_secret app_secret_key client_secret api_secret].freeze
      KEYS = ['api_key', 'verification_pin', *APP_SECRET_KEYS].freeze
      # Whose secret signs the number's events when it has none of its own
      # (AppSecret::INSTALLATION). Not a secret, but only the server writes it.
      APP_SECRET_OWNER = 'app_secret_owner'
      # `source` of a number connected in Meta's own window, whose token is then
      # of the installation's Meta app.
      EMBEDDED_SIGNUP = 'embedded_signup'
      # What the dashboard is told instead. Never stored.
      SAVED_KEYS = %w[api_key_saved app_secret_saved].freeze

      # The configuration as the dashboard may see it.
      def self.hide(config)
        config = hash(config)
        config.except(*KEYS, *SAVED_KEYS, APP_SECRET_OWNER)
              .merge('api_key_saved' => config['api_key'].present?, 'app_secret_saved' => signed?(config))
      end

      # A configuration that came from outside, with the stored secrets where it
      # brings none: whoever saves it was never shown them. A new app secret
      # replaces the old one under whatever name that was stored.
      def self.keep(config, stored)
        stored = hash(stored)
        config = hash(config).except(*SAVED_KEYS, APP_SECRET_OWNER).reject { |key, value| KEYS.include?(key) && value.blank? }
        KEYS.each { |key| config[key] = config[key].strip if config[key].is_a?(String) }
        kept = stored.slice(*KEYS, APP_SECRET_OWNER).compact_blank
        kept = kept.except(*APP_SECRET_KEYS, APP_SECRET_OWNER) if config.keys.intersect?(APP_SECRET_KEYS)
        kept.merge(true_source(config, stored))
      end

      # Whoever saves a number cannot make it one of Embedded Signup, for which
      # nothing is proved; and it is one no more with a token or a secret of the
      # app entered by hand.
      def self.true_source(config, stored)
        return config unless config['source'] == EMBEDDED_SIGNUP
        return config if stored['source'] == EMBEDDED_SIGNUP && !config.keys.intersect?(['api_key', *APP_SECRET_KEYS])

        config.except('source').merge(stored.slice('source').reject { |_key, source| source == EMBEDDED_SIGNUP })
      end
      private_class_method :true_source

      # Whether a secret is known that signs the number's events: its own, or
      # the installation's, as after Embedded Signup.
      def self.signed?(config)
        config.values_at(*APP_SECRET_KEYS, APP_SECRET_OWNER).any?(&:present?) || config['source'] == EMBEDDED_SIGNUP
      end

      # The secrets themselves, for whoever cuts them out of a text.
      def self.values(config)
        hash(config).values_at(*KEYS).compact_blank.map(&:to_s)
      end

      def self.hash(config)
        config.respond_to?(:to_h) ? config.to_h.stringify_keys : {}
      end
      private_class_method :hash
    end
  end
end
