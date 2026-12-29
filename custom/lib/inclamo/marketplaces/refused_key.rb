# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # A platform refused the key for one of its sites. Where not every shop is on
    # that site (Feed#optional), nobody says whether this is about the key or only
    # about the site; and a shop that is stopped for nothing gets no messages from
    # the other one either. So the key is checked once more, as when it was given.
    module RefusedKey
      module_function

      # Whether the key is good for nothing any more. `site` is nil where the
      # platform has one. Raises Marketplaces::Error when the check itself fails:
      # then nobody knows. No transaction is open around it.
      def sure?(connection, site, purpose:)
        adapter = Marketplaces.adapter_class(connection.platform)
        return true unless adapter.several_sites.include?(site) && adapter.feeds(connection).any? { |feed| feed.key == site && feed.optional }

        Marketplaces.with_fresh_token(connection, purpose: purpose, &:check)
        false
      rescue Error::Unauthorized
        true
      end
    end
  end
end
