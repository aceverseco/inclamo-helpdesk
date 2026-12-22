# frozen_string_literal: true

# Deleting the inbox of a TikTok Shop disconnects the shop (capability
# tiktok-shop-channel): its tokens are erased before the inbox goes, so
# nothing is received or sent for it afterwards. The inbox's conversations are
# deleted with it, so none is handed over.
#
# Comments (capability social-comments) follow the inboxes the same way: a new
# Page's inbox may get one for its comments, and comments stop with either of
# the two (Inclamo::Comments::Connections).
#
# Included through Chatwoot's extension hook,
# `Inbox.include_mod_with('Concerns::Inbox')` (app/models/inbox.rb:283).
module Custom::Concerns::Inbox
  extend ActiveSupport::Concern

  included do
    before_destroy :inclamo_disconnect_tiktok_shop, prepend: true
    before_destroy :inclamo_stop_comments, prepend: true
    after_create_commit :inclamo_offer_comments, if: :facebook?
  end

  private

  def inclamo_disconnect_tiktok_shop
    Inclamo::TiktokShopConnection.where(inbox_id: id).find_each do |connection|
      connection.disconnect!('inbox_deleted', hand_over: false) if connection.connected? || connection.access_token.present?
    end
  end

  def inclamo_stop_comments
    Inclamo::Comments::Connections.inbox_deleted(self)
  end

  def inclamo_offer_comments
    Inclamo::Comments::SyncInboxJob.perform_later(id) if Inclamo::Comments.platforms.any? && Inclamo::Comments.listed?(account_id)
  end
end
