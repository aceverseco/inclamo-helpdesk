# frozen_string_literal: true

# Tells the operator, once a day for one account, that it was refused a
# letter for its number of them (Inclamo::AccountLetters): somebody may be
# writing to strangers, or a good account needs a number of its own. Never whose
# account it is.
class Inclamo::AccountLetters::AlarmJob < ApplicationJob
  queue_as :low
  # Also when the invitation that was refused is undone.
  self.enqueue_after_transaction_commit = :never

  def perform(account_id, limit)
    url = Inclamo::Provisioning.helpdesk_url
    Inclamo::OperatorAlarm.raise_once("account_letters:#{account_id}",
                                      "Account #{account_id} on #{URI.parse(url).host} has reached its limit of letters for today (UTC). It has " \
                                      "#{limit} a day, the last fifth of them for answers to visitors only. If it writes to strangers, " \
                                      "suspend it: #{url}/super_admin/accounts/#{account_id}",
                                      every: Inclamo::OperatorAlarm.rest_of_the_day)
  end
end
