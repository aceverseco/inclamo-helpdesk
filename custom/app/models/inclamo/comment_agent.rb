# frozen_string_literal: true

# The store's switch "AI answers comments" (capability social-comments), off
# until an administrator turns it on (Inclamo::Comments::Agent::Switch). It is
# on for the agent that was connected then: when that one is disconnected its
# bot goes, and the switch with it. The row also stands for the store's turns:
# its lock lets one comment at a time take the last place under a ceiling.
class Inclamo::CommentAgent < ApplicationRecord
  belongs_to :account
  belongs_to :agent_bot, optional: true
  belongs_to :changed_by, class_name: 'User', optional: true

  validates :account_id, uniqueness: true

  def self.for(account_id)
    find_or_initialize_by(account_id: account_id)
  end

  # The switch that is on now, or nil. `connection` is the account's AI
  # connection when the caller has it.
  def self.on_for(account_id, connection: Inclamo::AiConnection.active_for(account_id))
    return unless connection&.agent_bot_id

    find_by(account_id: account_id, enabled: true, agent_bot_id: connection.agent_bot_id)
  end
end
