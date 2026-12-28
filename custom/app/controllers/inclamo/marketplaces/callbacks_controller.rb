# frozen_string_literal: true

# Where a platform with a sign-in sends the seller's browser back (capability
# olx-connection), with a code and the state the helpdesk gave its page
# (Inclamo::Marketplaces::AuthorizationState). The route names the platform. A
# browser redirect, not an API: it ends on the account's Marketplaces page, whose
# `result` says what happened and is all the address holds. The code is
# exchanged at most once, and only after the state was checked and used up.
#
# A state that is not this installation's names no account to go back to: a
# short page asks to start from the helpdesk's settings.
class Inclamo::Marketplaces::CallbacksController < ActionController::Base
  SETTINGS_PATH = '/app/accounts/%<account_id>d/settings/marketplaces?%<query>s'
  COOKIE = Inclamo::Marketplaces::AuthorizationState::COOKIE
  LANGUAGES = %w[uk en].freeze
  # OAuth's words (RFC 6749, 4.1.2.1) for an application that may not ask for
  # the access. No seller can change that, so it is not a seller who declined.
  APPLICATION_REFUSED = %w[invalid_scope unauthorized_client].freeze

  def show
    # Only the person's browser comes back here: a HEAD (a link checker, a
    # preview) uses nothing up.
    return head(:no_content) if request.head?

    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
    taken = Inclamo::Marketplaces::AuthorizationState.take(params[:state], cookies[COOKIE], platform: params[:platform])
    account = Account.find_by(id: taken.account_id) if taken.account_id
    account ? back(account, result(account, taken)) : unknown_state
  end

  private

  # One of the words the Marketplaces page knows.
  def result(account, taken)
    return :state_invalid unless taken.valid? && started_by_administrator?(account, taken.user_id)

    cookies.delete(COOKIE, path: Inclamo::Marketplaces::AuthorizationState.cookie_path(params[:platform]))
    return :application_refused if APPLICATION_REFUSED.include?(params[:error])

    # A platform sends no code when the person does not allow the access.
    code = params[:code]
    return :declined if params[:error].present? || !code.is_a?(String) || code.blank?

    Inclamo::Marketplaces::SignIn.finish(account: account, platform: params[:platform], country: taken.country, code: code,
                                         connection_id: taken.connection_id)
  end

  # The person who started has to be an administrator of the account still, the
  # account in use, and this browser signed in to the helpdesk as that person:
  # somebody else may sit at it by now.
  def started_by_administrator?(account, user_id)
    return false if account.suspended?

    member = AccountUser.find_by(account_id: account.id, user_id: user_id)
    member.present? && member.administrator? && signed_in?(member.user)
  end

  # Whether the dashboard's session in this browser is one of the user's. Its
  # token tells, not the email beside it: the dashboard's script leaves a plus
  # sign in a cookie as it is, and Rack reads that as a space.
  def signed_in?(user)
    kept = JSON.parse(cookies[Inclamo::Provisioning::EntrySession::SESSION_COOKIE].to_s)
    token, client = kept.values_at('access-token', 'client') if kept.is_a?(Hash)
    [token, client].all?(String) && user.valid_token?(token, client)
  rescue JSON::ParserError
    false
  end

  def back(account, result)
    redirect_to format(SETTINGS_PATH, account_id: account.id, query: { result: result }.to_query)
  end

  def unknown_state
    I18n.with_locale(browser_language) do
      title, text, link = %w[title unknown_state open_helpdesk].map do |key|
        ERB::Util.html_escape(I18n.t("inclamo.marketplaces.callback.#{key}"))
      end
      render status: :bad_request, html: <<~HTML.html_safe # rubocop:disable Rails/OutputSafety
        <!DOCTYPE html>
        <html lang="#{I18n.locale}"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>#{title}</title></head>
        <body style="font-family: sans-serif; max-width: 32rem; margin: 4rem auto; padding: 0 1rem; line-height: 1.5">
        <h1 style="font-size: 1.25rem">#{title}</h1><p>#{text}</p><p><a href="/app">#{link}</a></p>
        </body></html>
      HTML
    end
  end

  # The one of our languages the browser would rather have ("uk-UA,uk;q=0.9");
  # English without one.
  def browser_language
    wanted = request.headers['Accept-Language'].to_s.downcase.scan(/([a-z]+)[a-z0-9-]*\s*(?:;\s*q=([\d.]+))?/)
    ours = wanted.select { |found| LANGUAGES.include?(found.first) }
    ours.max_by { |_, quality| (quality || 1).to_f }&.first || 'en'
  end
end
