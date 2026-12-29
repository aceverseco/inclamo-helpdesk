# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Finds out whose shop a key opens where the platform does not say it
    # when it takes the key (capability marketplace-inbound): what it states with a
    # dialog tells (ThreadSummary#account_id), or the names of the dialogs, once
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
    #
    # The number also tells which dialogs our people began in another shop
    # (Adapter.foreign?): nobody there is a customer, and they are not read. They
    # go on waiting in our table and count with the others. So where they came
    # first, and their number was taken for the shop's own, its buyers outnumber
    # them in time; the number changes, and what the buyers wrote since the
    # connection comes in.
    #
    # Then that number may be of a shop connected here, by anybody: the one our
    # people write to. So a number that was counted stops nobody alone. Two keys
    # are of one shop when they open the same dialogs (.one_shop?) or when the
    # platform itself states one number for both, and a shop that had a number goes
    # on as it is.
    module ShopNumber
      PROBLEM = 'connected_elsewhere'
      # The latest dialogs of a shop that are looked for in the other one, and
      # how many of them it takes: a few might all be with our people.
      LATEST = 10
      ENOUGH = 3

      module_function

      # Answers whether the shop goes on being read. `shown` are the ids of the
      # dialogs that have just been seen, `stated` the numbers of the shop the
      # platform stated with them. More than one says nothing. A number that is
      # known is counted anew only while there is another one it could give way to.
      def settle!(connection, shown = [], stated = [])
        known = connection.external_account_id.presence
        return true if known && others(connection, known).empty?
        return settle_with_holders(connection, shown) if platform(connection).thread_ids_unique?

        stated = (stated.first if stated.one?)
        number = stated || certain(connection, known)
        return true if number.nil? || number == known

        rival = rival_of(connection, number)
        return keep(connection, number) unless rival
        return true if known || !(stated || one_shop?(connection, rival))

        settle_with(rival, connection, number)
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
        # The other one was given its number at the same moment: the next
        # reading finds it there.
        connection.reload
        true
      end

      # The ids of the dialogs that wait and are not to be read. While another
      # number has as many users as ours, or more, nobody can tell which is ours,
      # and nothing is left out. `seen` are the ids of those this reading brought:
      # the log says how many of them there were, once each.
      def strangers(connection, seen)
        known = connection.external_account_id.presence
        return [] unless known

        names = connection.threads.where(id: seen).pluck(:external_id)
        report(connection, 'have names that do not say whose they are', names.count { |name| platform(connection).foreign?(name, known).nil? })
        ids = others(connection, known)
        return [] unless ids.any? && certain(connection, known) == known

        report(connection, 'are of other shops and were passed by', (ids & seen).size)
        ids
      end

      def certain(connection, known)
        platform(connection).own_account(connection.threads.shown_to_key.pluck(:external_id), known)
      end

      def others(connection, known)
        connection.threads.waiting.pluck(:id, :external_id).filter_map { |id, name| id if platform(connection).foreign?(name, known) }
      end

      def platform(connection)
        Marketplaces.adapter_class(connection.platform)
      end

      def report(connection, what, count)
        Rails.logger.info("[inclamo] #{count} dialogs of #{connection.platform}, connection #{connection.id}, #{what}") if count.positive?
      end

      def rival_of(connection, number)
        Inclamo::MarketplaceConnection.live.where(platform: connection.platform, external_account_id: number)
                                      .where.not(id: connection.id).first
      end

      # Whether all the other shop talked about lately is here too: the dialogs of
      # the site by which a key is checked, so both have them from the first day.
      def one_shop?(connection, rival)
        lately = rival.threads.shown_to_key.where(site: platform(connection).several_sites.first.to_s).where.not(last_message_at: nil)
        names = lately.order(last_message_at: :desc, id: :desc).limit(LATEST).pluck(:site, :kind, :external_id)
        here = connection.threads.shown_to_key.where(external_id: names.map(&:last)).pluck(:site, :kind, :external_id)
        names.size >= ENOUGH && (names - here).empty?
      end

      def settle_with(rival, connection, number)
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
