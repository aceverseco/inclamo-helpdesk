# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # The marketplaces' entry in Inclamo::ExternalChannels, one for all of them:
    # what the shared places of the helpdesk need to know about the inbox of a
    # shop on a marketplace, connected now or before. What differs between the
    # platforms is asked of the adapter.
    class ExternalChannel
      # The survey asks a buyer to follow a link of ours, and a conversation is
      # opened on the platform, never from here.
      NEVER_ALLOWED = %i[survey start_conversation].freeze

      def self.for_inbox(inbox)
        connection = Inclamo::MarketplaceConnection.find_by(inbox_id: inbox.id)
        new(connection) if connection
      end

      def self.buyer?(contact)
        Inclamo::MarketplaceConnection.exists?(inbox_id: ContactInbox.where(contact_id: contact.id).select(:inbox_id))
      end

      def initialize(connection)
        @connection = connection
      end

      def platform
        @connection.platform
      end

      # By the site of the conversation's dialog, where a platform has several;
      # the platform's name for one this version does not know (after a return
      # to an earlier version).
      def channel(conversation)
        adapter ? adapter.channel(dialog(conversation)&.site) : platform
      end

      def send_service
        SendService
      end

      # A marketplace buyer's orders are the marketplace's.
      def store_refusal
        'marketplace_conversation'
      end

      def panel_state
        'marketplace'
      end

      def panel(conversation)
        dialog = dialog(conversation)
        { marketplace: { platform: platform, title: adapter ? adapter.title(dialog&.site) : platform,
                         counterpart: adapter&.counterpart, subject: dialog&.subject&.to_h, **writers(dialog), **key_notice } }
      end

      # `counterpart` is who writes to the shop: the buyer, or the platform's
      # own operator or support. `channel_rules` is what a reply may hold there;
      # the check before it leaves stays the helpdesk's (Outgoing).
      def ai_facts(conversation)
        { counterpart: adapter&.counterpart, subject: dialog(conversation)&.subject&.to_h, channel_rules: adapter&.rules&.for_ai }
      end

      def allows?(what)
        return false if NEVER_ALLOWED.include?(what) || adapter.nil?

        adapter.rules.allows_automatic?(what)
      end

      # Everybody of the platform's who writes to the shop is one contact
      # (Filing::OtherSide::SERVICE).
      def one_contact?
        adapter.present? && adapter.counterpart != :buyer
      end

      # The platforms are asked for messages, they do not send them.
      def answers_read_later?
        true
      end

      def reply_written!(message)
        Sending::Promise.make!(message)
      end

      # The connection goes with its inbox, and with it the key and what was
      # read: the shop is then free to be connected anew. The row is locked
      # before its feeds are touched, as when its key is replaced: in another
      # order the two could wait for each other.
      def inbox_deleted!
        @connection.with_lock { @connection.destroy! }
      rescue ActiveRecord::RecordNotFound
        # Gone already, with everything that belonged to it.
        nil
      end

      private

      # Who has written, where the platform does not say whose they are: an
      # administrator may say it (MarketplaceAuthorsController).
      def writers(dialog)
        authors = Authors.new(@connection).in_dialog(dialog)
        authors ? { connection_id: @connection.id, authors: authors.map(&:to_h) } : {}
      end

      # What whoever answers there should know of the shop's key, and only when
      # there is something: that it ends soon, or that the platform refuses it. A
      # shop connected by signing in has none.
      def key_notice
        return {} if adapter.nil? || adapter.oauth?
        return { key_refused: true } if @connection.refused? && @connection.problem == 'key_refused'

        { key_ends_in_days: @connection.key_ends_in_days }.compact
      end

      def dialog(conversation)
        @connection.threads.find_by(conversation_id: conversation.id) if conversation&.id
      end

      def adapter
        Marketplaces.adapter_class(platform)
      end
    end
  end
end
