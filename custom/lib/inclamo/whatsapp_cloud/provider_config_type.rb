# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The `provider_config` of a WhatsApp channel in the database: JSON as
    # Chatwoot writes it, with the secret keys (Secrets::KEYS) encrypted by the
    # application, as every other token is. The other keys stay as they are:
    # Chatwoot asks for them in SQL.
    #
    # In memory the secrets are always readable, so whoever compares, merges or
    # edits the configuration need not know. A value stored before this is read
    # as it stands and encrypted when the channel is next saved. An
    # installation without encryption keys keeps writing plain values. A secret
    # encrypted with other keys counts as not set, so an administrator can enter
    # it again: an error here would take the account's whole list of inboxes with it.
    class ProviderConfigType < ActiveRecord::ConnectionAdapters::PostgreSQL::OID::Jsonb
      # `strict` is for whoever writes back what was read, as the migration does:
      # a secret that cannot be read raises, and is not lost.
      def initialize(strict: false)
        super()
        @strict = strict
      end

      def serialize(value)
        super(change_secrets(value) { |secret| encrypt(secret) })
      end

      def deserialize(value)
        change_secrets(super) { |secret, name| decrypt(secret, name) }
      end

      # A round trip through JSON, as the JSON type does it, without encrypting
      # only to decrypt again.
      def cast(value)
        ActiveSupport::JSON.decode(ActiveSupport::JSON.encode(value)) unless value.nil?
      end

      private

      def change_secrets(config)
        return config unless config.is_a?(Hash) && Chatwoot.encryption_configured?

        config.to_h { |key, value| [key, Secrets::KEYS.include?(key.to_s) && value.present? ? yield(value, key) : value] }
      end

      # As JSON: the two-step PIN is a number and must come back as one.
      def encrypt(secret)
        encryptor.encrypt(ActiveSupport::JSON.encode(secret))
      end

      def decrypt(stored, name)
        return stored unless stored.is_a?(String) && encryptor.encrypted?(stored)

        ActiveSupport::JSON.decode(encryptor.decrypt(stored))
      rescue ActiveRecord::Encryption::Errors::Base => e
        raise if @strict

        Rails.logger.warn("Inclamo: the #{name} of a WhatsApp number cannot be read with this installation's encryption keys " \
                          "and counts as not set: #{e.class.name}")
        nil
      end

      def encryptor
        ActiveRecord::Encryption.encryptor
      end
    end
  end
end
