# frozen_string_literal: true

# Whom the account asked to join and who has not answered yet (capability
# account-invitation, ::Inclamo::Invitation). Asking is adding an agent
# (Custom::AgentBuilder); an administrator sees here who is waited for, asks one
# of them again and withdraws an invitation. An installation without the store
# app asks nobody and takes no answer, so its list is empty, also of those asked
# before.
class Api::V1::Accounts::Inclamo::InvitationsController < Api::V1::Accounts::BaseController
  include ::Inclamo::RequireAdministrator
  require_administrator 'inclamo.invitation.forbidden'
  rescue_from ::Inclamo::Invitation::NoMail, with: :render_error_response

  def index
    render json: { invitations: waiting.order(:created_at, :id).map { |invitation| shown(invitation) } }
  end

  # The same letter once more, with a new link and new days: refused as adding a
  # person is, and answered with the same words.
  def send_again
    waiting.find(params[:id]).ask_again(Current.user)
    render json: { invitation: 'sent', message: I18n.t('inclamo.invitation.sent') }, status: :accepted
  rescue AgentBuilder::LimitExceededError => e
    render_payment_required(e.message)
  end

  # Under the lock an answer is taken under: one who said yes first is a member,
  # and is removed as one.
  def destroy
    Current.account.with_lock { waiting.find(params[:id]).destroy! }
    head :no_content
  end

  private

  def waiting
    return ::Inclamo::Invitation.none unless ::Inclamo::Provisioning.enabled?

    ::Inclamo::Invitation.waiting.where(account_id: Current.account.id)
  end

  def shown(invitation)
    { id: invitation.id, email: invitation.email, role: invitation.role, letter_waits: invitation.letter_waits?,
      expires_at: invitation.created_at + ::Inclamo::Invitation::LIFETIME }
  end
end
