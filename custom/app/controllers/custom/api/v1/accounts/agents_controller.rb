# frozen_string_literal: true

# Adding a person to an account, changing one and removing one. Prepended
# through the extension hook at the end of Chatwoot's controller.
module Custom::Api::V1::Accounts::AgentsController
  # Nobody can be asked while no mail can leave: said as Chatwoot says that the
  # day's letters are used up, of one person and of several at once.
  def self.prepended(controller)
    controller.rescue_from Inclamo::Invitation::NoMail, with: :render_error_response
  end

  # On a hosted installation whoever is added is asked first
  # (Custom::AgentBuilder) and is no agent yet: the answer says that, the same of
  # a person who is a user here and of one who is not.
  def create
    super
    return unless @agent.is_a?(Inclamo::Invitation)

    render json: { invitation: 'sent', message: I18n.t('inclamo.invitation.sent') }, status: :accepted
  end

  # On a hosted installation the name of a person who works in several accounts
  # is theirs: every one of them shows it. What the account decides of them, the
  # role and the availability, is its administrator's still.
  def update
    return render_could_not_create_error(I18n.t('inclamo.invitation.name_is_theirs')) if renames_somebody_elses_user?

    super
  end

  private

  def renames_somebody_elses_user?
    name = agent_params[:name]
    Inclamo::Provisioning.enabled? && !name.nil? && name != @agent.name && @agent != current_user && @agent.account_users.count > 1
  end

  # Chatwoot deletes the user of one who was left without accounts by a job that
  # does not look again; ours does.
  def delete_user_record(agent)
    Inclamo::RemovedAgentJob.perform_later(agent) if agent.reload.account_users.blank?
  end
end
