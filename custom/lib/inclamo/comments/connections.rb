# frozen_string_literal: true

module Inclamo
  module Comments
    # Keeps the accounts of comments (Inclamo::CommentAccount) in step with the
    # Pages connected in Chatwoot, the installation's switches and the stores'
    # own (capability social-comments): the comments inbox, the Page's
    # subscription to its feed, and the reason an account stopped.
    module Connections
      module_function

      # Every connected Page and every account of comments; run every five
      # minutes (SyncConnectionsJob). A new sign-in changes the Page's channel, so
      # it is noticed here too.
      def sync_all; end

      # One Page's inbox: just connected, or asked about by an administrator.
      def sync_inbox(_inbox); end

      # An inbox is about to be deleted: a comments inbox, or the Page's inbox of
      # one or two accounts of comments. Called for every inbox, before the row goes.
      def inbox_deleted(_inbox); end
    end
  end
end
