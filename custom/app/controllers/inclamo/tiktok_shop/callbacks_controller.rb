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
  SETTINGS_PATH = '/app/accounts/%<account_id>d/settings/tiktok-shop'

  def show
    # Only the person's browser comes back here: a HEAD (a link checker, a
    # preview) uses nothing up.
    return head(:no_content) if request.head?

    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
    return page(:not_configured, :not_found) unless Inclamo::TiktokShop.configured?

    taken = Inclamo::TiktokShop::ConnectState.take(params[:state], cookies[Inclamo::TiktokShop::ConnectState::COOKIE])
    cookies.delete(Inclamo::TiktokShop::ConnectState::COOKIE, path: Inclamo::TiktokShop::ConnectState::COOKIE_PATH)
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

  # The user who pressed Connect, while still an administrator of the
  # account and the account still active.
  def administrator(account, user_id)
    return if account.suspended?

    AccountUser.find_by(account_id: account.id, user_id: user_id)&.then { |member| member.user if member.administrator? }
  end

  def back(account, outcome, counts = {})
    query = { result: outcome }.merge(counts.select { |_, count| count.positive? })
    redirect_to "#{format(SETTINGS_PATH, account_id: account.id)}?#{query.to_query}"
  end

  def page(reason, status)
    title = ERB::Util.html_escape(I18n.t('inclamo.tiktok_shop.callback.title'))
    text = ERB::Util.html_escape(I18n.t("inclamo.tiktok_shop.callback.#{reason}"))
    link = ERB::Util.html_escape(I18n.t('inclamo.tiktok_shop.callback.open_helpdesk'))
    render status: status, html: <<~HTML.html_safe # rubocop:disable Rails/OutputSafety
      <!DOCTYPE html>
      <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>#{title}</title></head>
      <body style="font-family: sans-serif; max-width: 32rem; margin: 4rem auto; padding: 0 1rem; line-height: 1.5">
      <h1 style="font-size: 1.25rem">#{title}</h1><p>#{text}</p><p><a href="/app">#{link}</a></p>
      </body></html>
    HTML
  end
end
