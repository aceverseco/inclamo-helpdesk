# frozen_string_literal: true

class Inclamo::SetupState < ApplicationRecord
  belongs_to :account
  validates :account_id, uniqueness: true

  # What setup shows, computed from the settings as they are now. An account
  # without a store (Inclamo::WithoutStore) needs a channel and nothing else,
  # and is given its website chat, whose code goes on the person's own site.
  # Once it has a store it needs what every account does.
  def overview
    connection = Inclamo::ShopifyConnection.find_by(account_id: account_id)
    app_row = Inclamo::Shopify::AppConnection.row_of(account_id)
    ai = Inclamo::AiConnection.active_for(account_id)
    members = account.account_users.order(:id).map { |member| [member.id, member.user_id, member.role, Inclamo::ActionPermissions.for(member)] }
    policies = Inclamo::ActionPermissions::ACTIONS.map { |action| Inclamo::AiPolicy.for(account, action).as_json }
    digests = { 'staff' => Inclamo::Ai::OrderAuthority.digest(members), 'ai' => Inclamo::Ai::OrderAuthority.digest(policies) }
    reviewed = digests.to_h { |step, digest| [step, reviews[step] == digest] }
    channels = account.inboxes.where.not(id: ai&.phone_inbox_id).order(:id).pluck(:id, :name)
    without_store = Inclamo::WithoutStore.account?(account_id)
    checks = { 'store' => connection&.working? || false, 'channels' => channels.any?, 'staff' => reviewed['staff'], 'ai' => reviewed['ai'] }
    checks = checks.slice('channels') if without_store
    actions = Inclamo::OrderAction.where(account_id: account_id, outcome: 'accepted').order(id: :desc).limit(10)
    {
      checks: checks, review_digests: digests, ready: checks.values.all?, complete: completed_at.present? && checks.values.all?,
      completed_at: completed_at, store: connection && { domain: connection.shop_domain, state: connection.status, checked_at: connection.last_checked_at },
      channels: channels.map { |id, name| { id: id, name: name } }, members_count: members.size,
      ai_connected: ai.present?, ai_state: ai&.state, without_store: without_store, website: without_store ? website_chat : nil,
      # The store app provisioned the account: its store connects through the app.
      managed_by_app: app_row.present?, through_app: Inclamo::Shopify::AppConnection.available?(app_row),
      order_actions: actions.map { |action| { action: action.action, order_number: action.order_number, completed_at: action.completed_at,
                                            conversation_id: action.conversation&.display_id } }
    }
  end

  private

  # The account's oldest website inbox: for a website account the one it was
  # made with, unless the team deleted that. `address` is nil for an account
  # without a site, whose chat is given by its link.
  def website_chat
    inbox = account.inboxes.where(channel_type: 'Channel::WebWidget').order(:id).first
    return unless inbox

    address = inbox.channel.website_url
    { inbox_id: inbox.id, address: Inclamo::SharedHost.at?(address) ? nil : Inclamo::SiteHost.shown(address),
      website_token: inbox.channel.website_token }
  end
end
