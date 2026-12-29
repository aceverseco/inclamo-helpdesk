# frozen_string_literal: true

module Inclamo
  # A website's address as people write it: without a scheme, with a path, with
  # its host in letters of any alphabet. One reading for the website an account
  # is made for (Provisioning::WebsiteAddress) and for the one the store app is
  # told (WebsiteAccountNotices::SiteAddress), and the way back to people's
  # letters for the pages that show it.
  module SiteHost
    # `user` is a name before the host, with its password. It is read after a
    # scheme only: without one it makes the text an email, which names no site.
    WRITTEN = %r{\A(?:(?<scheme>[a-z][a-z0-9+.-]*)://(?<user>[^/?\#\\]*@)?)?(?<host>[^/?\#\\:@]+)(?<port>:\d+)?(?:[/?\#\\]|\z)}i
    # A host with a label the network writes as `xn--`, alone or in an address.
    OF_ANOTHER_ALPHABET = /[a-z0-9.-]*xn--[a-z0-9.-]+/i
    # What people write a name with; not a sign that looks like a part of the
    # address, such as a slash of another alphabet.
    LETTERS = /\A[\p{L}\p{M}\p{N}.-]+\z/
    UNREADABLE = [Addressable::IDNA::PunycodeBadInput, Addressable::IDNA::PunycodeBigOutput, Addressable::IDNA::PunycodeOverflow].freeze

    module_function

    # The parts of a written address; nil when it does not read as one.
    def written(text)
      WRITTEN.match(text)
    end

    # The host in the form the network knows, which is `xn--` for letters of
    # another alphabet. Whether that is the name of a site is the caller's
    # question; nil when a browser would read another name than people do.
    def network_name(host)
      Addressable::IDNA.to_ascii(host.chomp('.')) unless host.match?(Meta::WebLink::MISREAD_IN_HOST)
    rescue *UNREADABLE
      nil
    end

    # A host, or an address with one, as people write it. A host that is not in
    # letters or does not lead back to the same name stays as the network has it.
    def shown(text)
      text.gsub(OF_ANOTHER_ALPHABET) do |host|
        name = Addressable::IDNA.to_unicode(host)
        name.match?(LETTERS) && network_name(name) == host ? name : host
      rescue *UNREADABLE
        host
      end
    end
  end
end
