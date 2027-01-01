# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Gives a shop another key (capability marketplace-connection). The key is
    # checked as at the connection; the inbox, its conversations and its
    # settings stay. A key that is not taken leaves the shop as it was.
    #
    # - A connected shop, or one whose key the platform stopped taking: reading
    #   goes on where it stopped. The places of its lists are remembered, for the
    #   case that the key is another shop's (MarketplaceConnection#undo_key!).
    # - A shop an administrator disconnected: it comes back to its inbox, and
    #   reading starts anew; what was written meanwhile is the shop's past.
    # - Without a key, a connected shop only gets the day its key ends, and the
    #   platform is not asked.
    #
    # `save` alone does the same for an account that signed in at its platform
    # again (SignIn), which was asked there.
    #
    # Answers the connection, or raises Refusal. A shop somebody disconnected
    # while the platform was asked stays disconnected, and the key is not kept:
    # the disconnection is the later word. A connection that was deleted with its
    # inbox meanwhile raises ActiveRecord::RecordNotFound.
    class ReplaceCredentials
      def self.call(...)
        new(...).call
      end

      # day_given: whether the request named the day at all; a day named as
      # empty is taken off.
      def initialize(connection:, credentials:, expires_on: nil, day_given: expires_on.present?)
        @connection = connection
        @credentials = credentials
        @expires_on = expires_on
        @day_given = day_given
        # As the request found the shop: the platform may take seconds to answer.
        @disconnected_at = connection.disconnected_at
      end

      def call
        # A platform this version does not know, after a return to an earlier one.
        raise Refusal, :platform_not_offered unless Marketplaces.adapter_class(@connection.platform)
        raise Refusal, :authorization_needed if Marketplaces.adapter_class(@connection.platform).oauth?

        key = EnteredKey.new(platform: @connection.platform, credentials: @credentials, expires_on: @expires_on)
        return change_day(key) if key.empty? && key.dated? && @day_given && @connection.connected?

        save(key, key.check!)
      end

      # `key`: an EnteredKey or a GrantedAccess the platform took.
      def save(key, identity)
        Refusal.when_taken do
          @connection.with_lock do
            next if disconnected_meanwhile?

            refuse_another_shop(identity)
            # Behind the lock: whatever the earlier key brought was written before.
            now = Time.current
            @connection.disconnected? ? start_anew(now) : remember_places
            @connection.update!(status: 'connected', problem: nil, problem_at: nil, disconnected_at: nil, last_success_at: now, key_entered_at: now,
                                external_account_id: identity.external_account_id || @connection.external_account_id,
                                **key.attributes(identity))
            @connection.remember_dialogs!(identity.dialogs)
            @connection.make_feeds_due!
          end
        end
        @connection
      end

      private

      # Somebody may have disconnected the shop meanwhile: then there is no key
      # the day could belong to.
      def change_day(key)
        day = key.expires_on
        @connection.with_lock { @connection.update!(credential_expires_on: day) if @connection.connected? }
        @connection
      end

      def disconnected_meanwhile?
        @connection.disconnected? && @connection.disconnected_at != @disconnected_at
      end

      # Only where both numbers are known: a platform need not tell whose a key is.
      def refuse_another_shop(identity)
        ours = @connection.external_account_id
        raise Refusal, :another_shop if ours && identity.external_account_id && identity.external_account_id != ours
      end

      def remember_places
        @connection.feeds.update_all('cursor_at_key = cursor') # rubocop:disable Rails/SkipsModelValidations
      end

      # The places the lists were read to are forgotten, so the first reading
      # takes the dialogs as they are now. Those that were still waiting to be
      # read are read at once where somebody is known to have written after the
      # moment from which messages are new. The others are left as if they had
      # never been seen, and that reading decides: not every platform tells when
      # the message they wait for was written.
      def start_anew(now)
        started_at = now - Connect::CLOCK_DIFFERENCE
        waiting = @connection.threads.waiting
        @connection.feeds.delete_all
        # rubocop:disable Rails/SkipsModelValidations
        waiting.update_all(failures: 0, read_after: nil)
        waiting.where(last_message_at: nil).or(waiting.where(last_message_at: ...started_at)).update_all(seen_marker: nil, read_marker: nil)
        # rubocop:enable Rails/SkipsModelValidations
        @connection.assign_attributes(started_at: started_at, connected_at: now)
      end
    end
  end
end
