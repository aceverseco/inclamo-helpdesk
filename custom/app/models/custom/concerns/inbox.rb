# frozen_string_literal: true

# What an inbox's own life brings with it here:
#
# - Deleting the inbox of an external channel (Inclamo::ExternalChannels)
#   disconnects it from its platform first: a TikTok Shop's tokens are erased
#   before the inbox goes, so nothing is received or sent for it afterwards.
# - The website chat of an account of a website is made, or the one its AI agent
#   stands in is deleted: the agent is looked after (Inclamo::WebsiteChatAgentJob),
#   so that a chat made anew has it without anybody pressing anything.
#
# An inbox takes a help center of its own account alone.
#
# Included through Chatwoot's extension hook,
# `Inbox.include_mod_with('Concerns::Inbox')` (app/models/inbox.rb:283).
module Custom::Concerns::Inbox
  extend ActiveSupport::Concern

  included do
    validate :inclamo_help_center_of_the_account, if: :portal_id_changed?
    before_destroy :inclamo_disconnect_external_channel, prepend: true
    # Before Chatwoot takes the bot off the inbox.
    before_destroy :inclamo_see_whether_the_agent_stands_here, prepend: true
    after_create_commit :inclamo_look_after_the_agent, if: :inclamo_chat_of_a_website_account?
    after_destroy_commit :inclamo_give_the_agent_another_chat, if: :inclamo_agent_stood_here
  end

  private

  attr_reader :inclamo_agent_stood_here

  # The same for one of another account and for one that does not exist.
  def inclamo_help_center_of_the_account
    errors.add(:portal, :invalid) if portal_id && portal&.account_id != account_id
  end

  def inclamo_disconnect_external_channel
    Inclamo::ExternalChannels.for(self)&.inbox_deleted!
  end

  def inclamo_see_whether_the_agent_stands_here
    @inclamo_agent_stood_here = inclamo_chat_of_a_website_account? && Inclamo::AiConnection.active_for(account_id)&.covers?(id)
    true
  end

  def inclamo_chat_of_a_website_account?
    web_widget? && account.present? && Inclamo::HelpCenterDoor.of_a_website?(account)
  end

  def inclamo_look_after_the_agent
    Inclamo::WebsiteChatAgentJob.perform_later(account_id)
  end

  # Under a name of its own: two callbacks after a commit with one name are one.
  def inclamo_give_the_agent_another_chat
    inclamo_look_after_the_agent
  end
end
