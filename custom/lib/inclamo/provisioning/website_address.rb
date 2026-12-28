# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The website a person names for their account, as `https://host`.
    module WebsiteAddress
      # A name of the public internet: labels of letters, digits and hyphens
      # with a dot between them. A name in other letters is read in the form
      # its registry keeps (`xn--`).
      HOST = /\A(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\z/
      # The longest name the DNS has.
      MAX_HOST = 253
      MAX_TEXT = 2048

      module_function

      # `example.com`, `http://Example.com/shop?a=1` and `https://example.com`
      # are all `https://example.com`: the scheme, a port and a path are
      # dropped. Nil for a text that names no website, an email among them.
      def read(text)
        host = host_of(text.to_s.strip).to_s.downcase.chomp('.')
        "https://#{host}" if host.length <= MAX_HOST && HOST.match?(host)
      end

      def host_of(text)
        return if text.length > MAX_TEXT

        text = "https://#{text}" unless text.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
        uri = URI.parse(text)
        uri.host if uri.is_a?(URI::HTTP) && uri.userinfo.nil?
      rescue URI::Error
        nil
      end
    end
  end
end
