# frozen_string_literal: true

# What the link in a sign-up letter opens (capability website-sign-up,
# Inclamo::WebsiteSignUp::Confirmation): a page that names the website and the
# e-mail, asks a new person for a name and a password and says that its button
# accepts the terms, and the account made from it. While signing up by e-mail is
# closed neither address is known (custom/config/routes.rb).
#
# The link's secret never reaches the router or the request log:
# InclamoSecretPath takes it out of the path, marks every answer here not to be
# cached and to send no referrer, and leaves the secret in the environment. The
# page's form sends it on under a name the log hides.
#
# Opening the link makes nothing, whoever opens it: mail services open links
# before the person does. Every way on is a bare Location, as `redirect_to`
# would write it to the log.
class Inclamo::WebsiteSignUpConfirmationController < ActionController::Base
  layout false

  # A page that sends no referrer names no origin either, so its own form comes
  # with "null", which Rails takes for another site's. The form's token is asked
  # for all the same.
  self.forgery_protection_origin_check = false

  # The address limit is asked before anything of the request is believed.
  skip_forgery_protection only: :too_many_attempts

  # The form is another visit's: the page is shown again with a token of this one.
  rescue_from(ActionController::InvalidAuthenticityToken) { shown_again :form_unknown }

  def show
    return head(:no_content) if request.head?

    @secret = request.env[InclamoSecretPath::SIGN_UP_SECRET]
    registration ? draw : turn_away(sign_up::Registration.missing(@secret))
  end

  def create
    @secret = field(:secret)
    confirmation = sign_up::Confirmation.new(@secret, name: field(:name), password: field(:password), terms_version: field(:terms_version))
    @registration = confirmation.registration
    result = confirmation.call
    case result.outcome
    when :signed_in then start_session(result)
    when :known, :second_factor, :asked_to_sign_in then go_to_login_page(result.outcome, result)
    when :terms_changed, :name_missing then draw notice: result.outcome, status: refused(result.outcome)
    when :password_refused then draw notice: :password_refused, lacking: result.lacking, status: refused(:password_refused)
    when :not_made then shown_again(:not_made)
    else turn_away(result.outcome)
    end
  end

  # Not a route: what Inclamo::WebsiteSignUp::Limits answers a password over the
  # address limit with. Nothing of it is read but the link, which stays good.
  def too_many_attempts
    @secret = field(:secret)
    return turn_away(sign_up::Registration.missing(@secret)) unless registration

    seconds = request.env.fetch(sign_up::Limits::WAIT)
    response.headers['Retry-After'] = seconds.to_s
    sign_up.note :too_many_attempts
    draw notice: :too_many_attempts, minutes: (seconds / 60.0).ceil, status: :too_many_requests
  end

  private

  def sign_up
    Inclamo::WebsiteSignUp
  end

  # The page's form as a person's browser sends it; nothing else is read.
  def field(name)
    fields = params[:sign_up]
    fields[name] if fields.is_a?(ActionController::Parameters) && fields[name].is_a?(String)
  end

  def registration
    @registration ||= sign_up::Registration.of_link(@secret)
  end

  def shown_again(outcome)
    @secret ||= field(:secret)
    return turn_away(sign_up::Registration.missing(@secret)) unless registration

    draw notice: :try_again, status: refused(outcome)
  end

  def refused(outcome)
    sign_up.note outcome
    :unprocessable_entity
  end

  def draw(notice: nil, lacking: [], minutes: nil, status: :ok)
    page = { registration: registration, secret: @secret, name: field(:name), notice: notice, lacking: lacking, minutes: minutes }
    I18n.with_locale(registration.language) { render 'inclamo/website_sign_up/confirm', formats: [:html], status: status, locals: page }
  end

  # To the sign-up page, which says why and lets them start again. Whoever used
  # the link has an account: to the login page, which opens the dashboard for
  # one who is signed in still.
  def turn_away(outcome)
    sign_up.note outcome
    page = sign_up.login_page(:account_ready, language: sign_up::Registration.language_of_used(@secret)) if outcome == :link_used
    head :found, location: page || sign_up.page_after(outcome, language: registration&.language)
  end

  # With the word that the account is ready. A session this browser still has may
  # be another user's, and the login page would not be shown to it.
  def go_to_login_page(outcome, result)
    cookies.delete(Inclamo::Provisioning::EntrySession::SESSION_COOKIE, path: '/')
    note outcome, result
    made = result.user.active_account_user.account_id if result.made
    head :found, location: sign_up.login_page(:account_ready, language: registration.language, made: made)
  end

  # An ordinary session of the dashboard, as the way back from Google gives one
  # (Inclamo::GoogleSignInController).
  def start_session(result)
    user = result.user
    return go_to_login_page(:refused, result) unless catch(:warden) { sign_in(:user, user, store: false, bypass: false) && true } == true

    session = Inclamo::Provisioning::EntrySession
    headers = session.start(user, request)
    cookies[session::SESSION_COOKIE] = session.cookie(headers, request)
    note :signed_in, result
    head :found, location: sign_up.first_page(user.active_account_user.account_id, made: result.made)
  end

  def note(outcome, result)
    user = result.user
    sign_up.note outcome, user_id: user&.id, account_id: user&.active_account_user&.account_id, made: result.made
  end
end
