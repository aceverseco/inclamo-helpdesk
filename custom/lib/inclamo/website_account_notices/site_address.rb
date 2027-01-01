# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # The address of a website inbox as the store app is told it: the origin of
    # an https:// site. Chatwoot's field takes any text and asks for "your
    # website domain", so it is read as people write it (SiteHost).
    #
    # There is no address without an inbox or a text, none for a site that is at
    # http:// by its own words, and none at a host that is nobody's own website,
    # such as this helpdesk's, which the inbox of an account without a site has
    # (SharedHost). Any other text that names no host does not read. The app is
    # then told nothing of the address and keeps the one it has, since the text
    # may be a slip, and the operator hears of it (Telling).
    class SiteAddress
      # A name with a dot in it, as each site of the public internet has.
      HOST = /\A[a-z0-9_-]+(?:\.[a-z0-9_-]+)+\z/i
      PLAIN = %r{\Ahttp://}i

      # What the inbox has; nil when there is no website inbox.
      def initialize(text)
        @text = text.to_s.strip
      end

      # `https://host`, with a port that is not the usual one, or nil.
      def origin
        return @origin if defined?(@origin)

        @origin = none? ? nil : read
      end

      def unreadable?
        !none? && origin.nil?
      end

      # The request's field: null for no address, and no field for one that
      # does not read.
      def field
        unreadable? ? {} : { site_url: origin }
      end

      private

      def none?
        @text.empty? || PLAIN.match?(@text) || SharedHost.at?(@text)
      end

      def read
        written = SiteHost.written(@text)
        return unless written && [nil, 'https'].include?(written[:scheme]&.downcase)

        host = SiteHost.network_name(written[:host])
        Provisioning::StorefrontAddress.origin("https://#{host}#{written[:port]}") if host && HOST.match?(host)
      end
    end
  end
end
