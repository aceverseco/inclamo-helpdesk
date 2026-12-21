# frozen_string_literal: true

# The account's TikTok Shop connections (capability tiktok-shop-channel):
# every member may list them; only administrators start an authorization and
# disconnect a shop. No answer carries a token.
#
# Not built yet: answers 501 after the administrator check.
class Api::V1::Accounts::Inclamo::TiktokShopConnectionsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator

  before_action -> { refuse_unless_administrator('inclamo.tiktok_shop.errors.forbidden') }, except: [:index]

  # GET .../tiktok_shop/connections
  def index
    not_implemented
  end

  # POST .../tiktok_shop/connections/connect: the address of TikTok's
  # authorization page, where the seller authorizes the app for a shop.
  # (Not named `authorize`: that is Pundit's method in Chatwoot's controllers.)
  def connect
    not_implemented
  end

  # DELETE .../tiktok_shop/connections/:id
  def destroy
    not_implemented
  end

  private

  def not_implemented
    render json: { error: 'not_implemented' }, status: :not_implemented
  end
end
