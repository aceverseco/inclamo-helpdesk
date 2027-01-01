# frozen_string_literal: true

# A transcript goes to whatever address was typed, so whoever asks for one when
# the account has no letter left (Inclamo::AccountLetters) is told so with
# Chatwoot's answer of too many. Prepended through the extension hook at the end
# of Chatwoot's controller.
module Custom::Api::V1::Accounts::ConversationsController
  def transcript
    return super if params[:email].blank? || @conversation.account.inclamo_letter_left?

    head :too_many_requests
  end
end
