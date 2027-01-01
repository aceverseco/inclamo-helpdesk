# frozen_string_literal: true

module Inclamo
  # Whom a request counts for where the overlay limits what one visitor may do
  # (WebsiteSignUp::Limits, GoogleSignIn::Limits, Provisioning::EntryLimits,
  # WebsiteWidget::VoiceLimit, Support::IntakeController): the address Rails
  # reads behind the installation's web server, and of an IPv6 one its network,
  # since a visitor has all the addresses of that and may use another each time.
  module VisitorNetwork
    # The bits of an IPv6 address that name the network of one visitor.
    PREFIX = 64

    module_function

    def of(request)
      address = IPAddr.new(request.remote_ip).native
      (address.ipv6? ? address.mask(PREFIX) : address).to_s
    rescue IPAddr::Error
      request.remote_ip
    end
  end
end
