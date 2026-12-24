# frozen_string_literal: true

# Where TikTok sends the seller's browser after the seller authorized the app
# for a shop (capability tiktok-shop-channel), with the authorization code and
# the state the helpdesk gave the authorization address
# (Inclamo::TiktokShop::ConnectState). A browser redirect, not an API: it
# ends on the account's TikTok Shop settings page, whose `result` says what
# happened. The code is exchanged at most once, and only after the state was
# checked and used up.
#
# A state that is not this installation's (none at all, as when the app is
# installed from TikTok's App Store, or a forged one) names no account to go
# back to: a short page asks to start from the helpdesk's settings instead.
class Inclamo::TiktokShop::CallbacksController < ActionController::Base
  include Inclamo::AuthorizationReturn

  SETTINGS_PATH = '/app/accounts/%<account_id>d/settings/tiktok-shop'

  def show
    return page(:not_configured, :not_found) unless Inclamo::TiktokShop.configured?

    taken = take_state(Inclamo::TiktokShop::ConnectState::STATE)
    return page(:invalid_state, :bad_request) if taken.outcome == :invalid

    account = Account.find_by(id: taken.account_id)
    return page(:invalid_state, :bad_request) unless account
    return back(account, 'expired') unless taken.valid?
    return back(account, 'forbidden') unless (user = administrator(account, taken.user_id))
    # TikTok sends `code=null&error=auth_denied` when the seller declines.
    return back(account, 'denied') if params[:error].present? || params[:code].blank? || params[:code] == 'null'

    result = Inclamo::TiktokShop::Connect.call(account: account, user: user, auth_code: params[:code].to_s)
    back(account, result.outcome, connected: result.connected.size, elsewhere: result.elsewhere.size)
  end

  private

  def back(account, outcome, counts = {})
    query = { result: outcome }.merge(counts.select { |_, count| count.positive? })
    redirect_to "#{format(SETTINGS_PATH, account_id: account.id)}?#{query.to_query}"
  end

  def page(reason, status)
    plain_page('inclamo.tiktok_shop.callback', reason, status)
  end
end
