# frozen_string_literal: true

module Inclamo
  # Shops on marketplaces as channels of the helpdesk (capability
  # marketplace-connection): each has a connection with its key
  # (Inclamo::MarketplaceConnection) and an API inbox of its own. What differs
  # between the platforms is in their adapters; everything else here names no
  # platform.
  #
  # The operator names the platforms offered for connection in
  # INCLAMO_MARKETPLACES. Shops connected before go on without it.
  module Marketplaces
    # The platforms this version knows, in alphabetical order. By name, so that
    # a code reload leaves no stale class here.
    ADAPTERS = {
      'prom' => 'Inclamo::Marketplaces::Adapters::Prom'
    }.freeze

    DIGEST_PURPOSE = 'inclamo-marketplace-credential'

    @reported = Concurrent::Set.new

    class << self
      def keys
        ADAPTERS.keys
      end

      # The keys of the platforms offered for connection. There is no word for
      # "all": each platform is switched on knowingly. A key this version does
      # not know is ignored, and logged once.
      def offered
        listed = ENV.fetch('INCLAMO_MARKETPLACES', '').split(',').map { |key| key.strip.downcase }.compact_blank
        (listed - keys).each { |key| report_unknown(key) }
        keys & listed
      end

      def offered?(key)
        offered.include?(key.to_s)
      end

      # The platform's adapter, offered or not, or nil for a key this version
      # does not know.
      def adapter_class(key)
        ADAPTERS[key.to_s]&.constantize
      end

      # An adapter for one piece of work with a shop: `purpose` is :check,
      # :poll or :reply. For :check the connection need not be saved.
      def adapter(connection, purpose:)
        ADAPTERS.fetch(connection.platform.to_s).constantize.new(connection, purpose: purpose)
      end

      # A key as it is kept: names as strings, no space around a value that was
      # pasted, nothing empty; nil when nothing is left.
      def tidy_credentials(value)
        value.to_h.stringify_keys.transform_values { |one| one.is_a?(String) ? one.strip : one }.compact_blank.presence
      end

      # What the same key is known by without being kept in the clear: an HMAC
      # with a secret of the installation. Only the fields the platform's form
      # asks for count. Nil when there is no key.
      def credential_digest(platform, credentials)
        fields = adapter_class(platform)&.credential_fields.to_a.map(&:name)
        key = tidy_credentials(credentials).to_h.slice(*fields)
        return if key.empty?

        secret = Rails.application.key_generator.generate_key(DIGEST_PURPOSE, 32)
        OpenSSL::HMAC.hexdigest('SHA256', secret, [platform.to_s, key.sort].to_json)
      end

      # The address of a stand-in the end-to-end tests control, or nil. Both
      # variables must be set, so production never leaves the platform's own.
      def stand_in_url(key)
        ENV.fetch("INCLAMO_MARKETPLACE_#{key.to_s.upcase}_URL", '').strip.presence if ENV['INCLAMO_E2E'] == '1'
      end

      private

      def report_unknown(key)
        return unless @reported.add?(key)

        Rails.logger.warn("[inclamo] INCLAMO_MARKETPLACES names #{key.first(40).inspect}, which is not a marketplace of this version")
      end
    end
  end
end
