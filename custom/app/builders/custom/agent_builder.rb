# frozen_string_literal: true

# Adding a person to an account, one by one or several at once. On a hosted
# installation nobody is added: whoever the person is, they are asked first, by a
# letter of ours, and the answer is the invitation in place of the user
# (Inclamo::Invitation). An installation without the store app adds them at once
# and sends Chatwoot's own invitation.
#
# Prepended through the extension hook at the end of Chatwoot's builder.
module Custom::AgentBuilder
  def perform
    return super unless Inclamo::Provisioning.enabled?

    Inclamo::Invitation.ask(account: account, inviter: inviter, email: email, name: name, role: role, availability: availability,
                            auto_offline: auto_offline)
  end
end
