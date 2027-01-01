# frozen_string_literal: true

module Inclamo
  # Hosts that are nobody's own website: services on which many people have a page
  # each, and this helpdesk, whose address a website inbox carries when there is
  # no site. What stands at such a host is not one person's words, so a website
  # account with one is an account without a site: nothing is moved into its
  # articles, and its widget offers no voice.
  module SharedHost
    # With every name under them, such as `uk-ua.facebook.com` and
    # `sites.google.com`: there too the host is shared by many people.
    WITH_NAMES_UNDER = %w[
      facebook.com fb.com fb.me m.me instagram.com threads.net threads.com tiktok.com youtube.com youtu.be x.com twitter.com linkedin.com
      pinterest.com t.me telegram.me telegram.org viber.com wa.me whatsapp.com
      google.com goo.gl g.page linktr.ee taplink.cc beacons.ai bio.link etsy.com ebay.com amazon.com
    ].freeze
    # Marketplaces that give a seller a site of their own on a name under them,
    # which is a website like any other.
    ALONE = %w[prom.ua bigl.ua olx.ua rozetka.com.ua shafa.ua].freeze

    module_function

    # Whether an address as people write it (SiteHost) is at one of them.
    def at?(address)
      written = SiteHost.written(address.to_s.strip)
      name = SiteHost.network_name(written[:host])&.downcase if written
      return false unless name

      name == of_the_helpdesk || ALONE.include?(name.sub(/\A(?:www|m)\./, '')) ||
        ".#{name}".end_with?(*WITH_NAMES_UNDER.map { |service| ".#{service}" })
    end

    def of_the_helpdesk
      URI.parse(Provisioning.helpdesk_url).host&.downcase
    rescue URI::InvalidURIError
      nil
    end
    private_class_method :of_the_helpdesk
  end
end
