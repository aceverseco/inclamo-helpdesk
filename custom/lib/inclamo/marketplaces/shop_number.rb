# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds out whose shop a key opens where the platform does not say it
    # (capability marketplace-inbound): the names of the dialogs tell, once
    # there are enough of them (Adapter.own_account), or the dialogs themselves
    # where a number names one on the whole platform (Adapter.thread_ids_unique?).
    # Two keys of one shop would file every message twice, so the connection whose
    # key was entered later is stopped, and the settings page says why. Mostly it
    # was connected later. But where a key of another shop was entered by mistake,
    # it is that connection which stops, and not the shop whose key it is.
    #
    # Only the dialogs the platform has shown to the present key of a connection
    # count for it, and what the key of a stopped one has brought is undone
    # (MarketplaceConnection#undo_key!). So with its own key it goes on.
    module ShopNumber
      PROBLEM = 'connected_elsewhere'

      module_function

      # Answers whether the shop goes on being read. `shown` are the ids of the
      # dialogs that have just been seen.
      def settle!(connection, shown = [])
        return true if connection.external_account_id.present?

        platform = Marketplaces.adapter_class(connection.platform)
        return settle_with_holders(connection, shown) if platform.thread_ids_unique?

        number = platform.own_account(connection.threads.shown_to_key.pluck(:external_id))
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

        if later?(rival, connection)
          leave(rival)
          return keep(connection, number)
        end
        stop(connection)
        false
      end

      # Nobody is given a number here, so this is asked at every reading.
      def settle_with_holders(connection, shown)
        later, earlier = holders_of(connection, shown).partition { |rival| later?(rival, connection) }
        later.each { |rival| stop(rival) }
        stop(connection) if earlier.any?
        earlier.empty?
      end

      # The connections that have one of the dialogs this reading is about: those
      # just seen and those that wait, so nothing is filed in a dialog another
      # one has. With the same buyer: that a number is one on the whole platform
      # may be no more than what an adapter was told, and a stranger's shop must
      # not be stopped for it.
      def holders_of(connection, shown)
        ours = connection.threads.shown_to_key
        dialogs = ours.waiting.or(ours.where(id: shown.to_a)).pluck(:site, :kind, :external_id, :buyer_id)
        return [] if dialogs.empty?

        others = others_than(connection)
        sites, kinds, numbers = dialogs.transpose
        held = Inclamo::MarketplaceThread.shown_to_key.where.not(buyer_id: nil)
                                         .where(connection_id: others.select(:id), site: sites.uniq, kind: kinds.uniq, external_id: numbers)
                                         .pluck(:connection_id, :site, :kind, :external_id, :buyer_id)
        others.where(id: held.filter_map { |id, *dialog| id if dialogs.include?(dialog) }.uniq).to_a
      end

      # The connections that read their shop, or will once they have a key again.
      # One that was stopped here has let go of it.
      def others_than(connection)
        others = Inclamo::MarketplaceConnection.live.where(platform: connection.platform).where.not(id: connection.id)
        others.where(problem: nil).or(others.where.not(problem: PROBLEM))
      end

      def later?(rival, connection)
        since = ->(one) { [one.key_entered_at, one.id] }
        (since.call(rival) <=> since.call(connection)).positive?
      end

      def stop(connection)
        connection.refuse!(PROBLEM) { connection.undo_key! }
      end

      # Stopped, whatever its key; the number is the other one's now.
      def leave(rival)
        stop(rival)
        rival.with_lock { rival.update!(external_account_id: nil) unless rival.disconnected? }
      end

      def keep(connection, number)
        connection.with_lock { connection.update!(external_account_id: number) if connection.connected? }
        true
      end
    end
  end
end
