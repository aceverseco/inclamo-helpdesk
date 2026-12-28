# frozen_string_literal: true

module Inclamo
  module ExternalChannels
    # Closes Chatwoot's public inbox API (/public/api/v1/inboxes/...) for the
    # API inbox of an external channel (capability external-channels). That API
    # takes a contact's source_id as its only credential, and a buyer's
    # source_id is the platform's own id of the buyer, which orders and the
    # conversation itself name, so with the inbox identifier anyone could read
    # a buyer's conversation, write into it as the buyer, or resolve it.
    # Nothing of such an inbox is served there: every path, the inbox itself
    # included, answers 404 as for an unknown inbox. Other inboxes are
    # untouched.
    #
    # Prepended to Public::Api::V1::InboxesController (custom/config/overlay.rb),
    # whose before_action set_inbox_channel the contacts, conversations and
    # messages controllers inherit.
    module PublicInboxGuard
      def show
        hide_external_channel!(::Channel::Api.find_by(identifier: params[:id]))
        super
      end

      private

      def set_inbox_channel
        super
        hide_external_channel!(@inbox_channel)
      end

      # The error an unknown identifier ends in, so that the two answers are the same.
      def hide_external_channel!(channel)
        raise ActiveRecord::RecordNotFound if ExternalChannels.for(channel&.inbox)
      end
    end
  end
end
