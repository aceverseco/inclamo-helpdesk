# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Sending
      # One call to the platform for a reply, with the shop as it is at this
      # moment: somebody may have disconnected it, or given it another key, since
      # the reply began to leave. A key the platform refuses stops the shop, as
      # it does when the shop is read.
      #
      # Whatever is written before a call has to be there for whoever comes after
      # a process that was killed in the middle of it, and nobody may wait for a
      # row as long as a platform thinks: so no transaction is open around it.
      class Shop
        def initialize(connection_id, adapter_class)
          @connection_id = connection_id
          @adapter = adapter_class
        end

        # What the block does with the adapter. Raises Marketplaces::Error, or
        # NotSent when the shop is not to be asked.
        def ask(&)
          raise 'a platform must not be asked inside a transaction' if in_transaction?

          connection = Inclamo::MarketplaceConnection.readable.find_by(id: @connection_id)
          raise NotSent.new(:not_connected, platform: @adapter.title) unless connection

          Marketplaces.with_fresh_token(connection, purpose: :reply, &)
        rescue Error::Unauthorized
          connection.refuse!
          raise
        end

        private

        def in_transaction?
          Inclamo::MarketplaceConnection.connection.current_transaction.joinable?
        end
      end
    end
  end
end
