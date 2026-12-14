# frozen_string_literal: true

# When the call's one message was posted in the account's Slack channel
# (Inclamo::Ai::Calls::SlackThread). It is set before the message is sent, in
# one statement that only an empty value lets through, so two jobs for the same
# call cannot both post; a message Slack did not take clears it again. Nothing
# of the message is kept.
class AddSlackPostedAtToInclamoCallConversations < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_call_conversations, :slack_posted_at, :datetime
  end
end
