# frozen_string_literal: true

module Inclamo
  module TiktokShop
    # Closes Chatwoot's public inbox API (/public/api/v1/inboxes/...) for the
    # API inbox of a TikTok Shop (capability tiktok-shop-channel). That API
    # takes a contact's source_id as its only credential, and the source_id of
    # a TikTok Shop buyer is TikTok's buyer user id, which orders and the
    # conversation itself name, so with the inbox identifier anyone could read
    # a buyer's conversation, write into it as the buyer, or resolve it.
    # Nothing of a TikTok Shop inbox is served there: every path, the inbox
    # itself included, answers 404 as for an unknown inbox. A comments inbox
    # (capability social-comments) is closed the same way: a commenter's
    # source_id is the platform's public id. Other inboxes are untouched.
    #
    # Prepended to Public::Api::V1::InboxesController (custom/config/overlay.rb),
    # whose before_action set_inbox_channel the contacts, conversations and
    # messages controllers inherit.
    module PublicInboxGuard
      def show
        return head(:not_found) if closed_channel?(::Channel::Api.find_by(identifier: params[:id]))

        super
      end

      private

      def set_inbox_channel
        super
        head(:not_found) if closed_channel?(@inbox_channel)
      end

      def closed_channel?(channel)
        inbox = channel&.inbox
        inbox.present? && (Mapping.tiktok_inbox?(inbox) || Inclamo::Comments::Mapping.comments_inbox?(inbox))
      end
    end
  end
end
