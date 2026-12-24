# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# Chatwoot's own addresses for the conversation of comments: closed on the
# public inbox API, and a message deleted only after the platform.
RSpec.describe 'A conversation of comments in Chatwoot' do
  include MetaCommentsStubs

  let(:thread) { create(:inclamo_comment_thread) }
  let(:account) { thread.account }
  let(:conversation) { thread.conversation }
  let(:inbox) { conversation.inbox }
  let(:administrator) { create(:user, account: account, role: :administrator) }

  around { |example| with_comments_on { example.run } }

  it 'is not served on the public inbox API, where another API inbox still is' do
    root = "/public/api/v1/inboxes/#{inbox.channel.identifier}"
    get root
    expect(response).to have_http_status(:not_found)
    get "#{root}/contacts/#{thread.contact_inbox.source_id}/conversations/#{conversation.display_id}/messages"
    expect(response).to have_http_status(:not_found)

    get "/public/api/v1/inboxes/#{create(:channel_api, account: account).identifier}"
    expect(response).to have_http_status(:ok)
  end

  describe 'deleting a message' do
    let(:message) { create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: 'It is 49 pounds') }

    def delete_message(message, conversation)
      delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{message.id}",
             headers: administrator.create_new_auth_token, as: :json
    end

    it 'waits for the platform' do
      deletion = instance_double(Inclamo::Comments::ReplyDeletion, perform: nil)
      allow(Inclamo::Comments::ReplyDeletion).to receive(:new).with(message: message, user: administrator).and_return(deletion)

      delete_message(message, conversation)

      expect(response).to have_http_status(:success)
      expect(deletion).to have_received(:perform)
      expect(message.reload.content_attributes['deleted']).to be(true)
    end

    it 'leaves the message with the reason when the platform refuses' do
      deletion = instance_double(Inclamo::Comments::ReplyDeletion)
      allow(Inclamo::Comments::ReplyDeletion).to receive(:new).and_return(deletion)
      allow(deletion).to receive(:perform).and_raise(Inclamo::Comments::NotAllowed.new(:platform_refused, reason: 'Not yours'))

      delete_message(message, conversation)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include('error' => 'platform_refused', 'reason' => 'Not yours')
      expect(message.reload).to have_attributes(content: 'It is 49 pounds', content_attributes: {})
    end

    it 'is as before in every other inbox' do
      allow(Inclamo::Comments::ReplyDeletion).to receive(:new)
      other = create(:conversation, account: account)
      message = create(:message, account: account, inbox: other.inbox, conversation: other, message_type: :outgoing)

      delete_message(message, other)

      expect(response).to have_http_status(:success)
      expect(message.reload.content_attributes['deleted']).to be(true)
      expect(Inclamo::Comments::ReplyDeletion).not_to have_received(:new)
    end
  end
end
