# frozen_string_literal: true

module Inclamo
  module Meta
    # Whose publications these are: a Facebook Page an account connected, or
    # the Instagram account linked to one. Both are read with the Page's token
    # and belong to the Page's inbox, whose members may see them.
    Source = Struct.new(:network, :external_id, :inbox, keyword_init: true) do
      # Every source of the inboxes the member may open, an inbox's Page first.
      def self.visible_to(user)
        inboxes = user.assigned_inboxes.where(channel_type: 'Channel::FacebookPage').includes(:channel)
        inboxes.sort_by(&:id).flat_map { |inbox| of(inbox) }.reverse.uniq(&:id).reverse
      end

      # The same as the database has it at this moment, for a request that
      # waited on someone else: whoever was removed from the account or the
      # inbox meanwhile sees nothing.
      def self.visible_now_to(user)
        ApplicationRecord.uncached do
          current = User.find_by(id: user.id)
          current&.current_account_user ? visible_to(current) : []
        end
      end

      # A Page keeps the id of an Instagram account that was linked to another
      # Page since, so two inboxes may name the same one: visible_to keeps the
      # inbox connected last.
      def self.of(inbox)
        page = inbox.channel
        [new(network: 'facebook', external_id: page.page_id, inbox: inbox),
         (new(network: 'instagram', external_id: page.instagram_id, inbox: inbox) if page.instagram_id.present?)].compact
      end

      def id
        "#{network}:#{external_id}"
      end

      # Whose name shoppers see: an Instagram account answers as itself. It is
      # not known before its first comment, and goes by the name of its Page then.
      def name
        @name ||= username || inbox.name
      end

      def token
        inbox.channel.page_access_token
      end

      private

      def username
        return unless network == 'instagram'

        MetaCommentSource.where(account_id: inbox.account_id, network: network, source_id: external_id).pick(:username)
      end
    end
  end
end
