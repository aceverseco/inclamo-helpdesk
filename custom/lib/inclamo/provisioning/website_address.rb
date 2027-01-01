# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The website a person names for their account, as `https://host`.
    module WebsiteAddress
      # A name of the public internet: labels of letters, digits and hyphens
      # with a dot between them. A name in other letters is asked in the form
      # the network knows (SiteHost).
      HOST = /\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\z/
      SCHEMES = [nil, 'http', 'https'].freeze
      MAX_TEXT = 2048

      module_function

      # `example.com`, `http://Example.com/shop?a=1` and `https://example.com`
      # are all `https://example.com`: the scheme, a port and a path are
      # dropped. Nil for a text that names no website, an email among them, and
      # for a host longer than the account's website inbox can keep.
      def read(text)
        host = host_of(text.to_s.strip)
        address = "https://#{host}"
        address if host && HOST.match?(host) && address.length <= StorefrontAddress::MAX_ORIGIN
      end

      # The address read, or nil for one at a host that is nobody's own website.
      def own(address)
        address unless SharedHost.at?(address)
      end

      def host_of(text)
        return if text.length > MAX_TEXT

        written = SiteHost.written(text)
        return unless written && written[:user].nil? && SCHEMES.include?(written[:scheme]&.downcase)

        SiteHost.network_name(written[:host])&.downcase
      end
      private_class_method :host_of
    end
  end
end
