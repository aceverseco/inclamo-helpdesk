# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds out whose shop a key opens where the platform does not say it
    # (capability marketplace-inbound): the names of the dialogs tell, once
    # there are enough of them (Adapter.own_account). Two keys of one shop would
    # file every message twice, so the one connected later is stopped, and the
    # settings page says why.
    module ShopNumber
      PROBLEM = 'connected_elsewhere'

      module_function

      # Answers whether the shop goes on being read.
      def settle!(connection)
        return true if connection.external_account_id.present?

        number = Marketplaces.adapter_class(connection.platform).own_account(connection.threads.pluck(:external_id))
        return true if number.nil?

        settle_with(rival_of(connection, number), connection, number)
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        # The other one was given its number at the same moment: the next
        # reading finds it there.
        connection.reload
        true
      end

      def rival_of(connection, number)
        Inclamo::MarketplaceConnection.live.where(platform: connection.platform, external_account_id: number)
                                      .where.not(id: connection.id).first
      end

      def settle_with(rival, connection, number)
        return keep(connection, number) unless rival

        later = [rival, connection].max_by { |one| [one.connected_at || one.created_at, one.id] }
        if later == rival
          leave(rival)
          return keep(connection, number)
        end
        connection.refuse!(PROBLEM)
        false
      end

      # Stopped, whatever its key; the number is the other one's now.
      def leave(rival)
        rival.refuse!(PROBLEM)
        rival.with_lock { rival.update!(external_account_id: nil) unless rival.disconnected? }
      end

      def keep(connection, number)
        connection.with_lock { connection.update!(external_account_id: number) if connection.connected? }
        true
      end
    end
  end
end
