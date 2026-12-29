# frozen_string_literal: true

# Signing in with Google (capability google-sign-in, Inclamo::GoogleSignIn):
# the address the login page's button leads to, and the one Google sends the
# person's browser back to. Browser redirects, not an API; while the operator
# has not set it up neither address is known (custom/config/routes.rb).
#
# An attempt of the sign-up page (capability website-sign-up,
# Inclamo::WebsiteSignUp) comes back here too: who the person is and where they
# are led are its own, the ways to come in are the same.
#
# Every way on is a bare Location. `redirect_to` would write the address to
# the log, and it may carry an attempt's state, a token or a password link.
class Inclamo::GoogleSignInController < ActionController::Base
  before_action :answer_a_browser

  # What the login page says after an outcome that signs nobody in; after any
  # other it says to try again. A person who declined on Google's page knows
  # why they are back.
  LOGIN_PAGES = { declined: nil, no_account: :no_account, other_mailbox: :other_mailbox }.freeze

  # Starts an attempt in this browser and goes on to Google's page.
  def start
    attempts = Inclamo::GoogleSignIn::Attempt
    attempt = attempts.issue(purpose: attempts::SIGN_IN)
    cookies[attempts::COOKIE] = attempts.cookie(attempt, request)
    go_to Inclamo::GoogleSignIn.authorize_url(attempt)
  end

  # The attempt is used up first, whatever came with it, and the code is
  # exchanged at most once, only for an attempt of this browser's.
  def callback
    attempt = taken_attempt
    identity = Inclamo::GoogleSignIn::Identity.new(Inclamo::GoogleSignIn::Exchange.identity_token(authorization_code), attempt)
    let_in admission(identity).call
  rescue Inclamo::GoogleSignIn::Refused => e
    turn_away e.outcome
  end

  private

  # Only the person's browser: a HEAD (a link checker, a preview) starts
  # nothing and uses nothing up.
  def answer_a_browser
    return head(:no_content) if request.head?

    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
  end

  # The cookie goes with the attempt it belongs to. An answer to another one,
  # such as an earlier press of the button in another tab, leaves it: this
  # browser's own attempt can still be finished.
  def taken_attempt
    attempts = Inclamo::GoogleSignIn::Attempt
    cookie = attempts.own_cookie(params[:state])
    cookie = attempts::COOKIE unless cookies.key?(cookie)
    @attempt = attempts.take(params[:state], cookies[cookie])
    refuse @attempt.outcome unless @attempt.valid?
    cookies.delete(cookie, path: Inclamo::GoogleSignIn::CALLBACK_PATH)
    refuse :attempt_unknown unless [attempts::SIGN_IN, attempts::SIGN_UP].include?(@attempt.purpose)
    @attempt
  end

  def signing_up?
    @attempt&.purpose == Inclamo::GoogleSignIn::Attempt::SIGN_UP
  end

  def admission(identity)
    signing_up? ? Inclamo::WebsiteSignUp::Admission.new(identity, @attempt.carried) : Inclamo::GoogleSignIn::Admission.new(identity)
  end

  def authorization_code
    refuse(params[:error] == 'access_denied' ? :declined : :google_refused) if params[:error].present?
    params[:code].is_a?(String) && params[:code].present? ? params[:code] : refuse(:answer_unreadable)
  end

  def refuse(outcome)
    raise Inclamo::GoogleSignIn::Refused, outcome
  end

  def let_in(result)
    case result.outcome
    when :signed_in then start_session(result)
    when :code_asked then hand_over(result, code_form(result))
    when :password_page then hand_over(result, Inclamo::Provisioning::PasswordLink.make(result.user))
    else turn_away(result.outcome, result)
    end
  end

  # An ordinary session of the dashboard, as an entry address gives one
  # (Inclamo::EntryController): Devise's sign-in for this request, which counts
  # it and refuses a user Devise would not let in, and Chatwoot's token.
  def start_session(result)
    user = result.user
    return turn_away(:refused, result) unless catch(:warden) { sign_in(:user, user, store: false, bypass: false) && true } == true

    session = Inclamo::Provisioning::EntrySession
    headers = session.start(user, request)
    cookies[session::SESSION_COOKIE] = session.cookie(headers, request)
    note :signed_in, result
    go_to Inclamo::WebsiteSignUp.first_page(user.active_account_user.account_id, made: signing_up? && result.made)
  end

  # The login page with Chatwoot's own token for a second factor that is still
  # asked for: five minutes long and worth nothing without the code. It stands
  # behind the `#`, which no server is sent.
  def code_form(result)
    made = result.user.active_account_user.account_id if signing_up? && result.made
    "#{login_page(made: made)}#mfa_token=#{Mfa::TokenService.new(user: result.user).generate_token}"
  end

  def login_page(word = nil, made: nil)
    return Inclamo::GoogleSignIn.login_page(word) unless signing_up?

    Inclamo::WebsiteSignUp.login_page(word, language: @attempt.carried['language'], made: made)
  end

  # On to a page that asks for more before there is a session: the login page
  # for the code, or the page to set a password, from where the second factor is
  # set up. A session this browser still has may be another user's, and the
  # login page would not be shown to it.
  def hand_over(result, address)
    cookies.delete(Inclamo::Provisioning::EntrySession::SESSION_COOKIE, path: '/')
    note result.outcome, result
    go_to address
  end

  def turn_away(outcome, result = nil)
    note outcome, result
    go_to page_after(outcome)
  end

  # The page the person came from. While people can sign up, the one for that
  # is also where the login page sends a person without an account. A user the
  # login page would refuse is told so there.
  def page_after(outcome)
    sign_up = Inclamo::WebsiteSignUp
    if sign_up.open?
      return sign_up.page_after(outcome, language: @attempt.carried['language']) if signing_up? && outcome != :refused
      return sign_up.page_after(outcome) if outcome == :no_account
    end
    login_page LOGIN_PAGES.fetch(outcome, :failed)
  end

  def go_to(address)
    head :found, location: address
  end

  # One line for each attempt that came back: the outcome and, when there is a
  # user, their number and their account's.
  def note(outcome, result)
    user = result&.user
    account_id = user&.active_account_user&.account_id
    return Inclamo::WebsiteSignUp.note(outcome, user_id: user&.id, account_id: account_id, made: result&.made) if signing_up?

    line = ["outcome: #{outcome}", ("user: #{user.id}" if user), ("account: #{account_id}" if account_id), made_safe(result, account_id)]
    Rails.logger.info("[inclamo google sign-in] #{line.compact.join(', ')}")
  end

  # A user made safe on the way (Provisioning::Claim) is recorded as one of the
  # store app's requests is, without a store and a request.
  def made_safe(result, account_id)
    return unless (claimed = result&.claimed)

    Inclamo::ProvisioningEvent.record(outcome: 'user_claimed', shop_domain: nil, request_id: nil, account_id: account_id, user_id: claimed.user_id)
    "made safe, accounts left: #{claimed.left_account_ids.join(' ').presence || 'none'}"
  end
end
