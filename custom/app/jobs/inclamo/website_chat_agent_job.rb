# frozen_string_literal: true

# A website chat of an account of a website was made, or the one its AI agent
# stood in was deleted: an agent that now stands in no website chat is given those
# without another bot (Inclamo::Ai::ChangeInboxes.add_website_inboxes). It is done
# here and not with the inbox, as the AI service is told first and may take its
# time.
#
# When the AI service refuses, the chats stay the team's, and an administrator
# ticks one on the page of the AI agent.
class Inclamo::WebsiteChatAgentJob < ApplicationJob
  queue_as :default

  # The agent is being connected or changed just now, or the AI service did not
  # answer: five minutes in all.
  retry_on Inclamo::Ai::Error::Busy, Inclamo::Ai::Error::NotAnswered, wait: 1.minute, attempts: 5 do |job, error|
    tell(job.arguments.first, error)
  end

  def self.tell(account_id, error)
    Rails.logger.warn("[inclamo] the AI agent of account #{account_id} was not given its website chats: #{error.class}")
  end

  def perform(account_id)
    account = Account.find_by(id: account_id)
    Inclamo::Ai::ChangeInboxes.add_website_inboxes(account) if account
  rescue Inclamo::Ai::Error::NotConnected
    # It is in every chat of the account from its connection on.
    nil
  rescue Inclamo::Ai::Error::Refused, Inclamo::Ai::Error::ChangeUnsupported, Inclamo::Ai::Error::NotApplied, Inclamo::Ai::Error::InboxHasBot => e
    self.class.tell(account_id, e)
  end
end
