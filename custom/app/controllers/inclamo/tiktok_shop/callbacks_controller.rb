# frozen_string_literal: true

# Where TikTok sends the seller's browser after the seller authorized the app
# for a shop (capability tiktok-shop-channel), with the authorization code and
# the state the helpdesk gave the authorization address. A browser redirect,
# not an API: it ends on the account's TikTok Shop settings.
#
# Not built yet: answers 501.
class Inclamo::TiktokShop::CallbacksController < ActionController::Base
  def show
    render json: { error: 'not_implemented' }, status: :not_implemented
  end
end
