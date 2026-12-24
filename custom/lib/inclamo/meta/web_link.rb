# frozen_string_literal: true

module Inclamo
  module Meta
    # A link the team chose for a publication. It is kept as an address only:
    # the helpdesk never opens it.
    module WebLink
      LIMIT = 2048
      SCHEMES = %w[http https].freeze
      # What a browser leaves out of a host, being invisible, or takes for its
      # dot. Encoded with the rest it would make a host of another name.
      MISREAD_IN_HOST = /[\p{DI}\u3002\uFF61]/
      HOST = /\A(?:\[[0-9a-f:.]+\]|[a-z0-9_.-]+)\z/i
      PORTS = 1..65_535

      # The address as it is stored, or nil when it is not an absolute web
      # address without a user name or password. A host or a path in another
      # alphabet is accepted and stored in the form browsers send.
      def self.normalize(text)
        # An address only shortens to a third when its escapes are undone.
        return if !text.is_a?(String) || text.length > LIMIT * 3 || text.match?(/[[:space:][:cntrl:]]/)

        uri = Addressable::URI.parse(text)
        return unless SCHEMES.include?(uri.scheme.to_s.downcase) && uri.host.present? && uri.userinfo.nil?
        return if Addressable::URI.unencode_component(uri.host).match?(MISREAD_IN_HOST)

        uri = uri.normalize
        address = uri.to_s
        address if address.length <= LIMIT && reachable?(uri) && URI.parse(address).host.present?
      rescue Addressable::URI::InvalidURIError, Addressable::IDNA::PunycodeBadInput, Addressable::IDNA::PunycodeBigOutput,
             Addressable::IDNA::PunycodeOverflow, URI::InvalidURIError, ArgumentError
        nil
      end

      # Whether browsers would open a normalized address at all: an escape in
      # the host or a port out of range is refused by them.
      def self.reachable?(uri)
        uri.host.match?(HOST) && (uri.port.nil? || PORTS.cover?(uri.port))
      end
      private_class_method :reachable?

      # The ways people write a stored address: as it is stored, with letters
      # for the percent codes (as the gallery's card shows it), and with the
      # host in its own alphabet too (as it was pasted).
      def self.forms(address)
        shown = Addressable::URI.parse(address).display_uri.to_s
        [address, *[address, shown].map { |one| Addressable::URI.unencode(one).scrub }]
      rescue StandardError
        [address]
      end
    end
  end
end
