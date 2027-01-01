# frozen_string_literal: true

# A filing for the specs of the reading: it makes a conversation of a dialog
# and one message of each it is given, with the key that keeps it from being
# filed twice. `filed` is what stands here in the end, `given` what each call
# brought.
RSpec.shared_context 'with messages filed' do
  let(:given) { [] }

  before do
    allow(Inclamo::Marketplaces::Filing).to receive(:call) do |thread, messages:, buyer:|
      given << [thread.external_id, messages.map(&:text), buyer&.name]
      file_for_specs(thread, messages)
    end
  end

  # Plain rows, without what Chatwoot does for a new conversation.
  def file_for_specs(thread, messages)
    thread.connection.while_connected do
      place = thread.connection.slice(:account_id, :inbox_id)
      known = thread.message_keys.pluck(:external_id)
      messages.reject { |one| known.include?(one.external_id) }.each do |one|
        thread.update!(conversation_id: Conversation.insert!(place, returning: :id).first['id']) unless thread.conversation_id
        message = place.merge(conversation_id: thread.conversation_id, message_type: 0, content: one.text, created_at: one.written_at)
        thread.message_keys.create!(kind: 'received', external_id: one.external_id,
                                    chatwoot_message_id: Message.insert!(message, returning: :id).first['id'])
      end
      true
    end
  end

  # The texts in all conversations of the shop, in no order of note.
  def filed(connection)
    Message.where(inbox_id: connection.inbox_id).pluck(:content)
  end
end
