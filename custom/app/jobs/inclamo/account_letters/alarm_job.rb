# frozen_string_literal: true

# Tells the operator, once a day for one account, that it was refused a
# letter for its number of them (Inclamo::AccountLetters), and which kinds of
# letters used it up: somebody may be writing to strangers, visitors may be, or a
# good account needs a number of its own. Never whose account it is.
class Inclamo::AccountLetters::AlarmJob < ApplicationJob
  queue_as :low
  # Also when the invitation that was refused is undone.
  self.enqueue_after_transaction_commit = :never

  def perform(account_id, limit)
    url = Inclamo::Provisioning.helpdesk_url
    sent = Inclamo::AccountLetters::Kinds.today(account_id)
    part = Inclamo::AccountLetters.part(limit)
    Inclamo::OperatorAlarm.raise_once("account_letters:#{account_id}",
                                      "Account #{account_id} on #{URI.parse(url).host} has reached its limit of letters for today (UTC). It has " \
                                      "#{limit} a day: #{part} at most for answers to visitors, and #{part} at most for all others. Sent today: " \
                                      "#{sent['transcripts']} transcripts (#{sent['for_visitors']} asked for by visitors), " \
                                      "#{sent['answers']} answers to visitors, #{sent['invitations']} invitations and letters that " \
                                      "confirm an address, #{sent['notices']} notices. Look at what it sent before you suspend it or give it " \
                                      "more, for many answers to new addresses can be one visitor's doing: " \
                                      "#{url}/super_admin/accounts/#{account_id}",
                                      every: Inclamo::OperatorAlarm.rest_of_the_day)
  end
end
