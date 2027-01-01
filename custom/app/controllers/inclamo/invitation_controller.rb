# frozen_string_literal: true

# What the link of an invitation opens (capability account-invitation,
# Inclamo::Invitation): a page that names the account, who invites and the role,
# and says what follows from a yes; and the press of its button, which makes the
# membership (Inclamo::Invitation::Answer). A person who is new here, or never
# confirmed the e-mail, gives a name and a password with it, as on the page of
# website sign-up. It gives nobody a session: who has the link proved the
# mailbox, and signs in as they always do.
#
# The link's secret never reaches the router or the request log
# (InclamoSecretPath), and the page's form sends it on under a name the log
# hides. Opening the link changes nothing, whoever opens it: mail services open
# links before the person does. Every way on is a bare Location, as
# `redirect_to` would write it to the log.
class Inclamo::InvitationController < ActionController::Base
  layout false

  # A page that sends no referrer names no origin either, so its own form comes
  # with "null", which Rails takes for another site's. The form's token is asked
  # for all the same.
  self.forgery_protection_origin_check = false

  # The address limit is asked before anything of the request is believed.
  skip_forgery_protection only: :too_many_attempts

  # The form is another visit's: the page is shown again with a token of this one.
  rescue_from(ActionController::InvalidAuthenticityToken) { shown_again :try_again }

  def show
    return head(:no_content) if request.head?

    draw_for invitation&.obstacle
  end

  def create
    result = invitation && Inclamo::Invitation::Answer.new(invitation, name: field(:name), password: field(:password)).call
    outcome = result&.outcome || :gone
    note outcome
    case outcome
    when :accepted, :member then go_to_account
    when :welcome then go_to_login_page(:account_ready)
    else draw_for outcome, lacking: result&.lacking
    end
  end

  # Not a route: what Inclamo::WebsiteSignUp::Limits answers a press over the
  # address limit with. Nothing of it is read but the link, which stays good.
  def too_many_attempts
    seconds = request.env.fetch(Inclamo::WebsiteSignUp::Limits::WAIT)
    response.headers['Retry-After'] = seconds.to_s
    note :too_many_attempts
    draw_for invitation&.obstacle || :too_many_attempts, minutes: (seconds / 60.0).ceil, status: :too_many_requests
  end

  private

  # Of the link, or of the page's form.
  def secret
    @secret ||= request.env[InclamoSecretPath::INVITATION_SECRET] || field(:secret)
  end

  # The page's form as a person's browser sends it; nothing else is read.
  def field(name)
    fields = params[:invitation]
    fields[name] if fields.is_a?(ActionController::Parameters) && fields[name].is_a?(String)
  end

  def invitation
    @invitation ||= Inclamo::Invitation.of_link(secret)
  end

  def shown_again(outcome)
    note outcome
    draw_for invitation&.obstacle || outcome
  end

  # A person who joined already, such as by an earlier press, is led on.
  def draw_for(outcome, status: request.get? ? :ok : :unprocessable_entity, **more)
    return draw(:gone, :gone) if invitation.nil? || outcome == :gone
    return go_to_account if outcome == :member

    draw(outcome, status, **more)
  end

  def draw(notice, status, lacking: nil, minutes: nil)
    language = Inclamo::WebsiteSignUp::Language.of(invitation&.language, request.headers['Accept-Language'])
    page = { invitation: (invitation unless notice == :gone), secret: secret, notice: notice, name: field(:name) || invitation&.name,
             lacking: lacking, minutes: minutes, language: language }
    I18n.with_locale(language) { render 'inclamo/invitation/show', formats: [:html], status: status, locals: page }
  end

  # The account, where the person is signed in; in any other browser the login
  # page, which opens the account after the sign-in. A person who said yes where
  # another user is signed in is told there that it counted; a link that is only
  # opened ends nobody's session.
  def go_to_account
    signed_in = Inclamo::Provisioning::EntrySession.user_of(request)
    return go_to_login_page unless signed_in
    return go_to_login_page(:account_ready) if request.post? && signed_in != (invitation.user || invitation.person)

    head :found, location: Inclamo::WebsiteSignUp.first_page(invitation.account_id, made: false)
  end

  # In the language of the letter, and with the word that the account is ready
  # for a person who has a password from this moment on, or said yes where another
  # user is signed in. The login page is not shown to a browser that keeps a
  # session; one that it still has here is over, or that other user's.
  def go_to_login_page(word = nil)
    cookies.delete(Inclamo::Provisioning::EntrySession::SESSION_COOKIE, path: '/')
    head :found, location: Inclamo::GoogleSignIn.login_page(word, language: invitation.language, account_id: invitation.account_id)
  end

  def note(outcome)
    Inclamo::Invitation.note outcome, invitation
  end
end
