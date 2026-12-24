# frozen_string_literal: true

# The account's TikTok Shop connections (capability tiktok-shop-channel):
# every member may list them; only administrators start an authorization and
# disconnect a shop. No answer carries a token.
class Api::V1::Accounts::Inclamo::TiktokShopConnectionsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator

  before_action -> { refuse_unless_administrator('inclamo.tiktok_shop.errors.forbidden') }, except: [:index]

  # GET .../tiktok_shop/connections: every shop the account connected, the
  # stopped ones too, connected first, with whether the installation offers
  # TikTok Shop and whether the AI agent answers each shop's inbox.
  def index
    ai = ::Inclamo::AiConnection.active_for(Current.account.id)
    records = ::Inclamo::TiktokShopConnection.where(account_id: Current.account.id).includes(:inbox).order(:id).to_a
    render json: {
      configured: ::Inclamo::TiktokShop.configured?,
      encryption_configured: Chatwoot.encryption_configured?,
      connections: records.sort_by { |record| [record.connected? ? 0 : 1, record.id] }.map { |record| present(record, ai) }
    }
  end

  # POST .../tiktok_shop/connections/connect: the address of TikTok's
  # authorization page, where the seller authorizes the app for a shop. The
  # address carries a state signed for this account and administrator
  # (Inclamo::TiktokShop::ConnectState), and this browser gets the cookie the
  # callback asks for. (Not named `authorize`: that is Pundit's method in
  # Chatwoot's controllers.)
  def connect
    return refuse(:not_configured) unless ::Inclamo::TiktokShop.configured?
    return refuse(:encryption_not_configured) unless Chatwoot.encryption_configured?

    state = ::Inclamo::TiktokShop::ConnectState
    issued = state.issue(account: Current.account, user: Current.user)
    cookies[state::COOKIE] = { value: issued.browser_token, path: state::COOKIE_PATH, httponly: true, same_site: :lax,
                               secure: request.ssl?, expires: state::LIFETIME.from_now }
    render json: { authorize_url: ::Inclamo::TiktokShop.authorize_url(state: issued.state) }
  end

  # DELETE .../tiktok_shop/connections/:id: the shop's tokens are erased, its
  # inbox stops receiving and sending, and the conversations the AI agent
  # holds there are handed to the team. The row and the inbox stay, with
  # their history; Connect brings the shop back to the same inbox.
  def destroy
    record = ::Inclamo::TiktokShopConnection.find_by!(account_id: Current.account.id, id: params[:id])
    record.disconnect!('disconnected') unless record.disconnected?
    head :no_content
  end

  private

  def present(record, ai)
    stopped = !record.connected?
    {
      id: record.id, shop_id: record.shop_id, shop_name: record.shop_name, shop_region: record.shop_region,
      status: record.status, reason: stopped ? record.last_error : nil,
      inbox_id: record.inbox_id, inbox_name: record.inbox&.name,
      ai_agent: record.inbox_id.present? && ai.present? && ai.covers?(record.inbox_id),
      connected_at: record.connected_at, disconnected_at: stopped ? record.disconnected_at : nil,
      authorization_expires_at: record.refresh_token_expires_at
    }
  end

  def refuse(code)
    render json: { error: code, message: I18n.t("inclamo.tiktok_shop.errors.#{code}") }, status: :unprocessable_entity
  end
end
