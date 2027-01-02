# frozen_string_literal: true

# Voice in the website widget (capability website-widget-experience;
# docs/ai-connector.md §1.5). A widget offers its "Talk to us" button only
# while four things hold: the inbox's `voice` setting is on, the installation
# names the account in INCLAMO_WIDGET_VOICE_ACCOUNTS (account ids separated by
# commas, or `*`; empty by default, so no account has voice), the account's AI
# agent answers in the inbox, the one that can take the call, and the AI
# service has not said that voice is off (capability widget-voice-availability).
# The voice endpoint checks the same, then the page the widget is framed in,
# which an account without a site has none of: it is offered no voice.
module Inclamo::WebsiteWidget::Voice
  ACCOUNTS_VARIABLE = 'INCLAMO_WIDGET_VOICE_ACCOUNTS'
  MAX_TIME_ZONE = 64

  module_function

  def rollout?(account_id)
    names = ENV.fetch(ACCOUNTS_VARIABLE, '').split(',').map(&:strip)
    names.include?('*') || names.include?(account_id.to_s)
  end

  # Whether the account's rollout reaches the inbox. That of a website account
  # without a site has no page to frame it; any other account's may well be on
  # the helpdesk's own address.
  def rollout_to?(inbox)
    rollout?(inbox.account_id) &&
      !(Inclamo::SharedHost.at?(inbox.channel.website_url) && Inclamo::HelpCenterDoor.of_a_website?(inbox.account))
  end

  # The account's live AI connection, when its agent answers in the inbox.
  def connection_for(inbox)
    record = Inclamo::AiConnection.active_for(inbox.account_id)
    record if record&.covers?(inbox.id) && record.agent_bot&.access_token.present?
  end

  # The connection that answers the inbox's voice sessions, or nil while the
  # switch is off, the account is not in the rollout or has no site, no agent
  # answers or the AI service can take no calls.
  def connection_offering(inbox, settings = nil)
    settings ||= Inclamo::WebsiteWidget.find_by(inbox_id: inbox.id)&.settings || {}
    return unless settings['voice'] == true && rollout_to?(inbox)

    record = connection_for(inbox)
    record if record&.voice_available?
  end

  # Whether the page the widget is framed in is the inbox's site: its host is
  # the host of the inbox's website address (with or without `www.`), or one
  # of the inbox's allowed domains (`*.` for any subdomain, as Chatwoot's
  # frame-ancestors reads them). A storefront inbox that carries the address
  # last named for its store serves the store's permanent Shopify address as
  # well, where the same pages are when the store does not redirect it.
  def site_page?(channel, page_origin)
    host = page_host(page_origin)
    return false unless host

    website = written_host(channel.website_url)
    return true if website && website.delete_prefix('www.') == host.delete_prefix('www.')

    return true if channel.allowed_domains.to_s.split(',').any? { |entry| allowed_domain?(entry, host) }

    host == Inclamo::Provisioning::StorefrontAddress.shopify_host(channel.inbox)
  end

  # The browser's IANA zone, when it is one; nothing else is passed on.
  def time_zone(value)
    return unless value.is_a?(String) && value.length <= MAX_TIME_ZONE && value.match?(%r{\A[A-Za-z0-9_+\-/]+\z})

    TZInfo::Timezone.get(value)
    value
  rescue TZInfo::InvalidTimezoneIdentifier
    nil
  end

  def page_host(value)
    return unless value.is_a?(String)

    uri = URI.parse(value.strip)
    uri.host.downcase.chomp('.') if %w[http https].include?(uri.scheme) && uri.host.present?
  rescue URI::InvalidURIError
    nil
  end

  # A website address as an administrator writes it: with or without a scheme or a path.
  def written_host(value)
    text = value.to_s.strip
    return if text.empty?

    text = "https://#{text}" unless text.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
    URI.parse(text).host&.downcase&.chomp('.')
  rescue URI::InvalidURIError
    nil
  end

  def allowed_domain?(entry, host)
    domain = entry.strip.downcase.sub(%r{\A[a-z][a-z0-9+.-]*://}, '').split('/').first.to_s.split(':').first.to_s.chomp('.')
    return false if domain.empty? || domain == '*'
    return host.end_with?(domain.delete_prefix('*')) if domain.start_with?('*.')

    host == domain
  end
end
