# frozen_string_literal: true

# Whether the AI service can take voice calls of the account's websites now, as
# it said last or as its refusal of a call showed (capability
# widget-voice-availability; Inclamo::Ai::VoiceState): off or not, the moment
# voice is back, empty when none was named, and the reason's code. Voice is
# available for every connection there is.
class AddVoiceStateToInclamoAiConnections < ActiveRecord::Migration[7.1]
  def change
    change_table :inclamo_ai_connections, bulk: true do |t|
      t.boolean :voice_off, null: false, default: false
      t.datetime :voice_off_until
      t.string :voice_off_reason
    end
  end
end
