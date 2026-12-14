# frozen_string_literal: true

# A third door to the AI agent: `operator`, a connection for calls only made
# from a shell on the installation (Inclamo::Ai::CallsOnly). Going back fails
# while a connection made by the operator exists.
class AllowOperatorInInclamoAiConnections < ActiveRecord::Migration[7.1]
  NAME = 'inclamo_ai_connections_connected_via'

  def up
    remove_check_constraint :inclamo_ai_connections, name: NAME
    add_check_constraint :inclamo_ai_connections, "connected_via IN ('page', 'app', 'operator')", name: NAME
  end

  def down
    remove_check_constraint :inclamo_ai_connections, name: NAME
    add_check_constraint :inclamo_ai_connections, "connected_via IN ('page', 'app')", name: NAME
  end
end
