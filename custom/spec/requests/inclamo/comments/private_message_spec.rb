# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/connected_comments')
require Rails.root.join('custom/spec/support/shopify_stubs')

# The one private message to a comment: sent once and in time, written into the
# Page's inbox once, and continued there by the person's answer (capability
# social-comments).
RSpec.describe 'The private message to a comment' do
  include_context 'with a comment on a connected Page'

  let(:sent) { [] }
  let(:action) { Inclamo::CommentAction.find_by(kind: 'private_message') }
  let(:direct_message) { comment.reload.direct_message }
  let(:direct_conversation) { direct_message.conversation }

  before { comment }

  def send_privately(text = 'Here is the lamp', user: agent, id: comment.id, **more)
    post "/api/v1/accounts/#{account.id}/inclamo/comments/items/#{id}/private_message",
         params: { private_text: text, **more }, headers: user.create_new_auth_token, as: :json
    response.parsed_body
  end

  def stub_sending(message_id: 'm_private_1', recipient_id: commenter_id)
    stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", { recipient_id: recipient_id, message_id: message_id }.compact, seen: sent)
  end

  describe 'on Facebook' do
    before { stub_sending }

    it "is written once into the Page's inbox, and is not sent again from there" do
      body = send_privately

      expect(response).to have_http_status(:created)
      expect(sent.map { |request| JSON.parse(request.body) }).to eq([{ 'recipient' => { 'comment_id' => comment.external_id }, 'message' => { 'text' => 'Here is the lamp' } }])
      expect(body['comment']['private_message']).to include('state' => 'sent', 'conversation_id' => direct_conversation.display_id)
      expect(body['action']).to include('kind' => 'private_message', 'outcome' => 'done', 'external_id' => 'm_private_1')
      expect(direct_message).to have_attributes(inbox: page_inbox, message_type: 'outgoing', content: 'Here is the lamp', source_id: 'm_private_1', sender: agent,
                                                status: 'sent')
      expect(direct_message.content_attributes).to include('inclamo_comment_id' => comment.id, 'inclamo_comment_action_id' => action.id)
      expect(action).to have_attributes(user: agent, content: 'Here is the lamp', message: direct_message)

      # Chatwoot's own send of it: a call would fail the example.
      SendReplyJob.perform_now(direct_message.id)
      expect(direct_message.reload.status).to eq('sent')
      expect(page_inbox.messages.count).to eq(1)
    end

    it 'opens its conversation from the comment, and the comment from its conversation' do
      send_privately

      expect(direct_conversation.additional_attributes).to include('inclamo_comment_conversation' => conversation.display_id)
      expect(direct_conversation.contact).to eq(conversation.contact)
      expect(direct_conversation.contact_inbox.source_id).to eq(commenter_id)
    end

    it 'loses its words with the direct conversation, and stays the one private message of the comment' do
      send_privately
      proposal = create(:inclamo_comment_proposal, comment: comment, action: 'private_message', state: 'done', comment_action: action,
                                                   proposed_text: 'Here is the lamp', introduction: 'I am the AI assistant')

      direct_conversation.destroy!

      expect(action.reload).to have_attributes(content: nil, outcome: 'done')
      expect(proposal.reload).to have_attributes(state: 'done', proposed_text: nil, introduction: nil)
      expect(comment.reload.text).to be_present
      expect(send_privately['error']).to eq('private_message_sent')
    end

    it "is continued by the person's answer in the same conversation" do
      send_privately
      # Chatwoot asks for the person's profile whenever they write.
      stub_request(:get, %r{\A#{MetaCommentsStubs::GRAPH}/#{commenter_id}\?}).to_return(status: 200, body: { first_name: 'Olena', id: commenter_id }.to_json)
      incoming = { messaging: { sender: { id: commenter_id }, recipient: { id: MetaCommentsStubs::PAGE_ID }, timestamp: 1, message: { mid: 'm_answer', text: 'I take it' } } }
      Webhooks::FacebookEventsJob.perform_now(incoming.to_json)

      expect(direct_conversation.messages.where(message_type: %i[incoming outgoing]).pluck(:source_id)).to eq(%w[m_private_1 m_answer])
      expect(page_inbox.conversations.count).to eq(1)
    end

    it 'is not doubled by its echo' do
      send_privately
      echo = { messaging: { sender: { id: MetaCommentsStubs::PAGE_ID }, recipient: { id: commenter_id }, timestamp: 1,
                            message: { mid: 'm_private_1', text: 'Here is the lamp', is_echo: true, app_id: MetaCommentsStubs::META_APP_ID } } }
      Webhooks::FacebookEventsJob.perform_now(echo.to_json)

      expect(page_inbox.messages.count).to eq(1)
    end

    it 'goes into the conversation the person has open with the Page' do
      known = create(:contact, account: account)
      contact_inbox = create(:contact_inbox, contact: known, inbox: page_inbox, source_id: commenter_id)
      resolved = create(:conversation, account: account, inbox: page_inbox, contact: known, contact_inbox: contact_inbox, status: :resolved)
      open = create(:conversation, account: account, inbox: page_inbox, contact: known, contact_inbox: contact_inbox)

      send_privately

      expect(direct_conversation).to eq(open)
      expect(resolved.messages.outgoing).to be_empty
    end

    it 'is kept as sent when Meta names no id, and is not sent again either' do
      stub_sending(message_id: nil, recipient_id: nil)

      expect(send_privately['action']).to include('outcome' => 'done', 'external_id' => nil)
      expect(direct_message.source_id).to eq("inclamo-comment-action-#{action.id}")
      SendReplyJob.perform_now(direct_message.id)
    end

    it 'is sent even when it cannot be written down, which is logged without its text' do
      allow(Conversation).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'Here is the lamp')
      allow(Rails.logger).to receive(:error)

      expect(send_privately['comment']['private_message']).to include('state' => 'sent', 'conversation_id' => nil)
      expect(response).to have_http_status(:created)
      expect(Rails.logger).to have_received(:error)
        .with("[inclamo comments] private message #{action.id} was sent and not written into inbox #{page_inbox.id}: ActiveRecord::StatementInvalid")
    end
  end

  describe 'on Instagram' do
    let(:platform) { 'instagram' }

    def instagram_event(sender:, recipient:, **message)
      [{ 'id' => MetaCommentsStubs::INSTAGRAM_ID, 'time' => 1,
         'messaging' => [{ 'sender' => { 'id' => sender }, 'recipient' => { 'id' => recipient }, 'timestamp' => 1, 'message' => message.stringify_keys }] }]
    end

    def echo
      instagram_event(sender: MetaCommentsStubs::INSTAGRAM_ID, recipient: commenter_id, mid: 'm_private_1', text: 'Here is the lamp', is_echo: true)
    end

    it "is in one conversation of the Instagram inbox with the person's answer, whatever echo comes" do
      stub_sending
      send_privately

      Webhooks::InstagramEventsJob.perform_now(echo)
      Webhooks::InstagramEventsJob.perform_now(instagram_event(sender: commenter_id, recipient: MetaCommentsStubs::INSTAGRAM_ID, mid: 'm_answer', text: 'I take it'))

      expect(direct_conversation.messages.where(message_type: %i[incoming outgoing]).pluck(:source_id)).to eq(%w[m_private_1 m_answer])
      expect(direct_conversation.additional_attributes).to include('type' => 'instagram_direct_message', 'inclamo_comment_conversation' => conversation.display_id)
      expect(page_inbox.conversations.count).to eq(1)
    end

    it 'takes over the echo that was faster than the answer to the call' do
      create(:contact_inbox, contact: conversation.contact, inbox: page_inbox, source_id: commenter_id)
      stub_request(:post, %r{\A#{MetaCommentsStubs::GRAPH}/#{MetaCommentsStubs::GRAPH_VERSION}/#{MetaCommentsStubs::PAGE_ID}/messages\?}).to_return do
        Webhooks::InstagramEventsJob.perform_now(echo)
        { status: 200, body: { recipient_id: commenter_id, message_id: 'm_private_1' }.to_json }
      end

      send_privately

      expect(page_inbox.messages.count).to eq(1)
      expect(direct_message).to have_attributes(source_id: 'm_private_1', sender: agent, content: 'Here is the lamp')
      expect(direct_message.content_attributes).to include('inclamo_comment_action_id' => action.id)
      expect(direct_message.content_attributes).not_to include('external_echo')
    end

    it "is written where the answers come when Instagram's own sign-in is connected too" do
      stub_request(:post, %r{\Ahttps://graph\.instagram\.com/}).to_return(status: 200, body: '{}')
      channel = create(:channel_instagram, account: account, instagram_id: MetaCommentsStubs::INSTAGRAM_ID)
      stub_sending
      send_privately

      Webhooks::InstagramEventsJob.perform_now(instagram_event(sender: commenter_id, recipient: MetaCommentsStubs::INSTAGRAM_ID, mid: 'm_answer', text: 'I take it'))

      expect(direct_conversation.inbox).to eq(channel.inbox)
      expect(direct_conversation.messages.where(message_type: %i[incoming outgoing]).pluck(:source_id)).to eq(%w[m_private_1 m_answer])
      expect([channel.inbox.conversations.count, page_inbox.conversations.count]).to eq([1, 0])
    end

    it 'is refused above 1,000 bytes' do
      expect(send_privately('ї' * 501)['error']).to eq('text_too_long')
      expect(Inclamo::CommentAction.count).to eq(0)
    end
  end

  # Nothing is stubbed in these unless said: a call to the platform would fail the example.
  describe 'what is not sent' do
    it 'is a second one to the same comment' do
      stub_sending
      send_privately

      expect(send_privately('And in black')['error']).to eq('private_message_sent')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(sent.size).to eq(1)
    end

    it 'is one to a comment of eight days ago, an own or a deleted comment, or an empty one' do
      comment.update!(written_at: 8.days.ago)
      expect(send_privately).to include('error' => 'private_message_too_late', 'message' => include('7 days'))
      comment.update!(written_at: 6.days.ago, state: 'deleted_by_author')
      expect(send_privately['error']).to eq('comment_deleted')
      expect(send_privately(id: create(:inclamo_comment, :own, thread: thread).id)['error']).to eq('own_comment')
      comment.update!(state: 'visible')
      expect(send_privately(" \n")['error']).to eq('text_missing')
      expect(Inclamo::CommentAction.count).to eq(0)
    end

    it 'is one of an account whose comments are off' do
      store.update!(enabled: false)

      expect(send_privately['error']).to eq('not_receiving')
    end

    it 'is one the platform refused, which may be tried again' do
      stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", graph_error(10_903, message: 'This user cannot reply'), status: 400)
      expect(send_privately).to include('error' => 'platform_refused', 'reason' => 'This user cannot reply')
      expect(comment.reload).to have_attributes(private_message_state: 'refused', direct_message: nil)
      expect(page_inbox.messages.count).to eq(0)

      stub_sending
      send_privately
      expect(response).to have_http_status(:created)
    end

    it 'is another one after a call whose answer was lost' do
      stub_graph_silence(:post, "#{MetaCommentsStubs::PAGE_ID}/messages")
      expect(send_privately['error']).to eq('outcome_unknown')
      expect(response).to have_http_status(:bad_gateway)
      expect(comment.reload.private_message_state).to eq('unknown')

      expect(send_privately['error']).to eq('private_message_sent')
    end
  end

  # The text and the link are ProductOffer's; here is how the message uses them.
  describe 'with a product' do
    let(:product_id) { 'gid://shopify/Product/1' }
    let(:lamp) do
      { id: product_id, title: 'Desk lamp', status: 'ACTIVE', onlineStoreUrl: 'https://shop.example.com/products/lamp', featuredMedia: nil,
        variants: { pageInfo: { hasNextPage: false }, nodes: [] } }
    end

    before do
      create(:inclamo_shopify_connection, account: account)
      stub_shopify(:product_by_id, data: { product: lamp })
    end

    it "leaves with the product's link, which carries the action's id" do
      stub_sending
      expect(send_privately('Desk lamp, 49 pounds', product_id: product_id)['action']).to include('product_id' => product_id)

      text = "Desk lamp, 49 pounds\nhttps://shop.example.com/products/lamp?utm_source=facebook&utm_medium=comment_dm&utm_campaign=inclamo_comments" \
             "&utm_content=#{action.id}"
      expect(JSON.parse(sent.first.body)['message']).to eq('text' => text)
      expect(direct_message.content).to eq(text)
      expect(action.content).to eq(text)
    end

    it 'is refused when there is no such product or the text is too long with the link' do
      expect(send_privately('a' * 1_990, product_id: product_id)['error']).to eq('text_too_long')
      stub_shopify(:product_by_id, data: { product: nil })
      expect(send_privately(product_id: product_id)['error']).to eq('product_not_found')
      expect(Inclamo::CommentAction.count).to eq(0)
    end
  end
end
