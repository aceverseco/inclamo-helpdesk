# frozen_string_literal: true

# The letter with a help center's DNS record goes to whatever address was
# typed, so it counts among the account's letters of the day
# (Inclamo::AccountLetters). Prepended through the extension hook at the end of
# Chatwoot's controller.
module Custom::Api::V1::Accounts::PortalsController
  def send_instructions
    account = Current.account
    raise CustomExceptions::Account::EmailLimitExceeded.new({}) unless account.within_email_rate_limit?

    super
    account.increment_email_sent_count if response.successful?
  end
end
