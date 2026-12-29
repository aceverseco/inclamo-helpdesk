# frozen_string_literal: true

# The letter with a help center's DNS record goes to whatever address was
# typed, so it counts among the account's letters of the day
# (Inclamo::AccountLetters::Receivers), and whoever asks for one that has no room
# is told so. Prepended through the extension hook at the end of Chatwoot's
# controller.
module Custom::Api::V1::Accounts::PortalsController
  def send_instructions
    raise CustomExceptions::Account::EmailLimitExceeded.new({}) unless Current.account.within_email_rate_limit?

    super
  end
end
