# frozen_string_literal: true

module Inclamo
  # Shops on marketplaces as channels of the helpdesk (capability
  # marketplace-connection): each has a connection with its key
  # (Inclamo::MarketplaceConnection) and an API inbox of its own. What differs
  # between the platforms is in their adapters; everything else here names no
  # platform. A platform with a sign-in in place of a key (Adapter.oauth?) is
  # connected by SignIn, and its access is renewed by with_fresh_token.
  #
  # The operator names the platforms offered for connection in
  # INCLAMO_MARKETPLACES. Shops connected before go on without it. Those whose
  # public questions and reviews are read, shown and answered here he names in
  # INCLAMO_MARKETPLACE_PUBLIC (capability rozetka-questions-and-reviews).
  module Marketplaces
    # The platforms this version knows, in alphabetical order. By name, so that
    # a code reload leaves no stale class here.
    ADAPTERS = {
      'epicentr' => 'Inclamo::Marketplaces::Adapters::Epicentr',
      'monomarket' => 'Inclamo::Marketplaces::Adapters::Monomarket',
      'olx' => 'Inclamo::Marketplaces::Adapters::Olx',
      'prom' => 'Inclamo::Marketplaces::Adapters::Prom',
      'rozetka' => 'Inclamo::Marketplaces::Adapters::Rozetka'
    }.freeze

    DIGEST_PURPOSE = 'inclamo-marketplace-credential'

    # Where a platform sends the browser back after a sign-in. The address is
    # also entered in the application at the platform; config/routes.rb draws it.
    RETURN_PATH = '/inclamo/%<platform>s/callback'

    @reported = Concurrent::Set.new

    class << self
      def keys
        ADAPTERS.keys
      end

      # The keys of the platforms offered for connection. There is no word for
      # "all": each platform is switched on knowingly. A key this version does
      # not know is ignored, and so is a platform that lacks a setting of its own
      # here; each is logged once.
      def offered
        ready, unready = named_in('INCLAMO_MARKETPLACES').partition { |key| adapter_class(key).configured? }
        unready.each { |key| report('INCLAMO_MARKETPLACES', key, "#{adapter_class(key).missing_setting}, so it is not offered (docs/marketplaces.md)") }
        ready
      end

      def offered?(key)
        offered.include?(key.to_s)
      end

      # The platforms whose public texts the operator has switched on; none by
      # default. Whether they are offered for connection is another matter.
      def public_platforms
        ready, without = named_in('INCLAMO_MARKETPLACE_PUBLIC').partition { |key| adapter_class(key).public_texts? }
        without.each { |key| report('INCLAMO_MARKETPLACE_PUBLIC', key, 'whose public texts this version does not read') }
        ready
      end

      def public_texts?(key)
        public_platforms.include?(key.to_s)
      end

      # The lists that are read of a shop: the adapter's, without the public ones
      # where the operator has not switched them on.
      def feeds(connection)
        lists = adapter_class(connection.platform)&.feeds(connection).to_a
        public_texts?(connection.platform) ? lists : lists.reject(&:public)
      end

      # The platform's adapter, offered or not, or nil for a key this version
      # does not know.
      def adapter_class(key)
        ADAPTERS[key.to_s]&.constantize
      end

      # An adapter for one piece of work with a shop: `purpose` is :check, :poll,
      # :public (a page of a public list) or :reply. For :check the connection need
      # not be saved; a saved one is asked through with_fresh_token.
      def adapter(connection, purpose:)
        ADAPTERS.fetch(connection.platform.to_s).constantize.new(connection, purpose: purpose)
      end

      # One call to the platform of a saved connection: yields its adapter and
      # answers what the block does. For a platform with a sign-in the access is
      # renewed before the call when it has ended, and once more when the platform
      # refuses it (FreshToken); the block is then run a second time, so it holds
      # one call and nothing else, and no database transaction is open around it.
      def with_fresh_token(connection, purpose:, &)
        FreshToken.new(connection, purpose: purpose).call(&)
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
        digest([platform.to_s, key.sort]) if key.any?
      end

      # The same for an account that signed in: its tokens change, its number
      # at the platform does not.
      def account_digest(platform, external_account_id)
        digest([platform.to_s, external_account_id.to_s])
      end

      # The whole address of RETURN_PATH on this installation.
      def return_url(key)
        "#{ENV.fetch('FRONTEND_URL', '').strip.chomp('/')}#{format(RETURN_PATH, platform: key)}"
      end

      # The address of a stand-in the end-to-end tests control, or nil. Both
      # variables must be set, so production never leaves the platform's own.
      def stand_in_url(key)
        ENV.fetch("INCLAMO_MARKETPLACE_#{key.to_s.upcase}_URL", '').strip.presence if ENV['INCLAMO_E2E'] == '1'
      end

      private

      def digest(value)
        secret = Rails.application.key_generator.generate_key(DIGEST_PURPOSE, 32)
        OpenSSL::HMAC.hexdigest('SHA256', secret, value.to_json)
      end

      # The platforms of this version a setting names, in our order.
      def named_in(setting)
        listed = ENV.fetch(setting, '').split(',').map { |key| key.strip.downcase }.compact_blank
        (listed - keys).each { |key| report(setting, key, 'which is not a marketplace of this version') }
        keys & listed
      end

      def report(setting, key, trouble)
        Rails.logger.warn("[inclamo] #{setting} names #{key.first(40).inspect}, #{trouble}") if @reported.add?([setting, key])
      end
    end
  end
end
