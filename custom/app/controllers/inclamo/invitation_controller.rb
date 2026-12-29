# frozen_string_literal: true

# What the link of an invitation opens (capability account-invitation,
# Inclamo::Invitation): a page that names the account, who invites and the role,
# and says what follows from a yes; and the press of its button, which makes the
# membership. It gives no session and asks for no password: who has the link
# proved the mailbox, and signs in as they always do.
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

  # The form is another visit's: the page is shown again with a token of this one.
  rescue_from(ActionController::InvalidAuthenticityToken) { shown_again :try_again }

  def show
    return head(:no_content) if request.head?

    draw_for invitation&.obstacle
  end

  def create
    outcome = invitation ? invitation.accept : :gone
    note outcome
    return go_to_account if %i[accepted member].include?(outcome)

    draw_for outcome
  end

  private

  # Of the link, or of the page's form as a person's browser sends it; nothing
  # else is read.
  def secret
    fields = params[:invitation]
    @secret ||= request.env[InclamoSecretPath::INVITATION_SECRET] ||
                (fields[:secret] if fields.is_a?(ActionController::Parameters) && fields[:secret].is_a?(String))
  end

  def invitation
    @invitation ||= Inclamo::Invitation.of_link(secret)
  end

  def shown_again(outcome)
    note outcome
    draw_for invitation&.obstacle || outcome
  end

  # A person who joined already, such as by an earlier press, is led on.
  def draw_for(outcome)
    return draw(:gone, :gone) if invitation.nil? || outcome == :gone
    return go_to_account if outcome == :member

    draw(outcome, request.get? ? :ok : :unprocessable_entity)
  end

  def draw(notice, status)
    language = Inclamo::WebsiteSignUp::Language.of(invitation&.language, request.headers['Accept-Language'])
    page = { invitation: (invitation unless notice == :gone), secret: secret, notice: notice }
    I18n.with_locale(language) { render 'inclamo/invitation/show', formats: [:html], status: status, locals: page }
  end

  # The dashboard opens the account for a person who is signed in in this
  # browser, and its login page for anybody else.
  def go_to_account
    head :found, location: Inclamo::WebsiteSignUp.first_page(invitation.account_id, made: false)
  end

  def note(outcome)
    Inclamo::Invitation.note outcome, invitation
  end
end
