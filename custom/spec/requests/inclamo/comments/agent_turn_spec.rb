# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# A comment's turn as the AI agent's calls make it (docs/ai-connector.md §5.6,
# docs/behavior/social-comments/agent.md): what it reads, what becomes of each
# action, and whose the conversation is afterwards.
RSpec.describe "The AI agent's turn at a comment" do
  include_context 'with the AI agent in the comments'

  describe 'what it reads' do
    it 'is the post, the comment, the thread and what is still allowed' do
      earlier = create(:inclamo_comment, thread: thread, text: 'Nice', written_at: 3.hours.ago)
      create(:inclamo_comment, :own, thread: thread, text: 'Thank you!', written_at: 2.hours.ago)
      earlier.deleted_by_author!

      body = agent_calls(:get)

      expect(response).to have_http_status(:ok)
      expect(body).to include('platform' => 'facebook', 'where_to_buy' => nil,
                              'allowed' => { 'reply' => true, 'send_product' => true, 'private_message' => true, 'hide' => true, 'like' => true })
      expect(body['post']).to eq('id' => commented_post.id.to_s, 'kind' => 'post', 'caption' => 'Our new desk lamp', 'url' => 'https://www.facebook.com/example/posts/1',
                                 'product' => nil, 'suggested_product' => nil)
      expect(body['comment']).to eq('id' => comment.id.to_s, 'text' => 'How much is the lamp?', 'author' => 'Jamie Example', 'created_at' => comment.written_at.utc.iso8601,
                                    'attachment' => nil)
      expect(body['thread'].map { |one| one.values_at('author', 'text', 'state') })
        .to eq([['person', '', 'deleted'], ['store', 'Thank you!', 'visible'], ['person', 'How much is the lamp?', 'visible']])
    end

    it 'names what a comment came with' do
      comment.update!(attachment_type: 'photo')

      body = agent_calls(:get)

      expect([body['comment'], body['thread'].sole]).to all(include('text' => 'How much is the lamp?', 'attachment' => 'photo'))
    end

    it 'has the confirmed product with its price and stock of now, and none when the store does not answer' do
      stub_lamp(price: '52.50', available: false)
      confirm_lamp

      expect(agent_calls(:get)['post']['product'])
        .to eq('product_id' => lamp_id, 'variant_id' => nil, 'title' => 'Desk lamp', 'price' => { 'amount' => '52.50', 'currency' => 'GBP' }, 'available' => false)

      stub_shopify(:product_by_id, status: 500)
      expect(agent_calls(:get)['post']['product']).to be_nil
      expect(response).to have_http_status(:ok)
    end

    it 'says what the platform and the time no longer permit' do
      comment.update!(written_at: 8.days.ago, state: 'hidden', liked: true)

      expect(agent_calls(:get)['allowed']).to eq('reply' => false, 'send_product' => false, 'private_message' => false, 'hide' => false, 'like' => false)
    end

    it 'is refused for a comment that is gone, one nobody gave the agent, and a conversation without comments' do
      comment.deleted_by_author!
      expect([agent_calls(:get), response.status]).to eq([{ 'error' => 'comment_deleted' }, 410])

      other = another_thread
      expect([agent_calls(:get, conversation: other.conversation), response.status]).to eq([{ 'error' => 'no_comment' }, 404])

      connection.update!(inbox_ids: [store.inbox_id, page_inbox.id])
      create(:agent_bot_inbox, inbox: page_inbox, agent_bot: bot)
      direct = create(:conversation, account: account, inbox: page_inbox)
      expect(agent_calls(:get, conversation: direct)).to include('error' => 'not_comment')
      expect(response).to have_http_status(:conflict)
    end

    it 'names the platform in the ordinary history too' do
      get "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}/messages", headers: { 'api_access_token' => bot.access_token.token }, as: :json

      expect(response.parsed_body).to include('channel' => 'facebook_comment', 'status' => 'pending')
    end
  end

  describe 'a person who wants to buy' do
    let(:platform) { 'instagram' }

    before do
      stub_lamp
      stub_private_messages
      confirm_lamp
    end

    it 'gets the product privately at once, and the public line waits as a draft in an open conversation' do
      product = proposes(:send_product)
      line = proposes(:reply, text: '£49.00, in stock. We sent you the link in Direct.')

      expect(product).to eq('outcome' => 'done', 'id' => proposals.first.id.to_s)
      expect(line).to eq('outcome' => 'draft', 'id' => proposals.last.id.to_s)
      expect(conversation.reload.status).to eq('pending')
      expect(finishes).to eq('open')
      expect(conversation.reload).to have_attributes(status: 'open', ai_assignee: nil)

      action = Inclamo::CommentAction.find_by!(kind: 'private_message')
      expect(sent_texts).to eq(["I am the AI assistant of Example Store.\n\nHere is the lamp.\n\nDesk lamp, £49.00\n" \
                                "https://shop.example.com/products/desk-lamp?utm_source=instagram&utm_medium=comment_dm&utm_campaign=inclamo_comments&utm_content=#{action.id}"])
      expect(action).to have_attributes(user: nil, outcome: 'done')
      message = comment.reload.direct_message
      expect(message).to have_attributes(sender: bot, inbox: page_inbox)
      expect(message.content_attributes['inclamo_comment']).to eq('action_id' => proposals.first.id.to_s, 'from_draft' => false, 'conversation_id' => conversation.display_id)
      expect(conversation.messages.outgoing).to be_empty
    end

    it 'answers the same action a second time as the first' do
      first = proposes(:send_product)

      expect(proposes(:send_product, text: 'Once more')).to eq(first)
      expect(sent.size).to eq(1)
      expect(proposes(:private_message)).to eq('outcome' => 'refused', 'reason' => 'already_sent')
    end

    it 'is offered no product that nobody confirmed and the comment does not name, nor one that is sold out' do
      unbind_lamp
      expect(proposes(:send_product)).to eq('outcome' => 'refused', 'reason' => 'no_product')

      comment.update!(text: 'Do you still have the desk lamps?')
      stub_lamp(available: false)
      expect(proposes(:send_product)).to eq('outcome' => 'refused', 'reason' => 'product_not_available')

      stub_shopify(:product_by_id, data: { product: nil })
      expect(proposes(:send_product)).to eq('outcome' => 'refused', 'reason' => 'product_not_available')
      expect(sent).to be_empty
    end

    it 'gets the product the comment itself names' do
      unbind_lamp
      comment.update!(text: 'Do you still have the desk lamps?')

      expect(proposes(:send_product)).to include('outcome' => 'done')
      expect(finishes).to eq('resolved')
    end

    it 'is refused above the length the platform takes, before anything is sent' do
      expect(proposes(:private_message, text: 'ї' * 500)).to eq('outcome' => 'refused', 'reason' => 'text_too_long')
    end
  end

  describe 'the mode of a category' do
    it 'keeps a public answer to a product question as a draft' do
      expect(proposes(:reply, category: 'product_question')).to include('outcome' => 'draft')
      expect(finishes).to eq('open')
      expect(enqueued_jobs.pluck('job_class')).not_to include('Inclamo::Comments::Agent::PublishReplyJob')
    end

    it 'hides spam, publishes nothing and resolves the conversation' do
      stub_hiding

      expect(proposes(:hide, category: 'spam')).to include('outcome' => 'done')
      expect(finishes).to eq('resolved')
      expect(comment.reload).to be_hidden
      expect(comment.actions.pluck(:kind, :user_id)).to eq([['hide', nil]])
      expect(section(:get, "posts/#{commented_post.id}/conversations", filter: 'hidden')['conversations'].pluck('id')).to eq([conversation.display_id])
    end

    it 'shows a hidden scam to the team' do
      stub_hiding

      expect(proposes(:hide, category: 'scam')).to include('outcome' => 'done')
      expect(finishes).to eq('open')
    end

    it 'leaves a complaint visible and with the team, whatever its mode' do
      expect(proposes(:hide, category: 'complaint')).to eq('outcome' => 'refused', 'reason' => 'complaint_not_hidden')
      expect(proposes(:reply, category: 'complaint')).to eq('outcome' => 'refused', 'reason' => 'team_only')
      expect(finishes).to eq('open')

      in_mode('complaint', 'auto')
      other = comes('A disgrace of a store', of: another_thread)
      expect(proposes(:hide, comment: other, category: 'complaint')).to eq('outcome' => 'refused', 'reason' => 'complaint_not_hidden')
      expect(other.reload).to be_visible
    end

    it 'is the strictest of the categories the agent named for the comment' do
      stub_hiding
      stub_private_messages
      expect(proposes(:hide, category: 'complaint')).to eq('outcome' => 'refused', 'reason' => 'complaint_not_hidden')
      expect(proposes(:hide, category: 'abuse')).to eq('outcome' => 'refused', 'reason' => 'complaint_not_hidden')
      expect(comment.reload).to be_visible
      expect(finishes).to eq('open')

      in_mode('order_question', 'team_only')
      other = comes('Where is my order?', of: another_thread)
      expect(proposes(:private_message, comment: other, category: 'order_question')).to eq('outcome' => 'refused', 'reason' => 'team_only')
      expect(proposes(:private_message, comment: other)).to eq('outcome' => 'refused', 'reason' => 'team_only')
      expect(sent).to be_empty
    end

    it 'keeps as a draft what one of the named categories drafts, and has no answer that one of them has not' do
      in_mode('wants_to_buy', 'auto', automatic_replies: true)
      expect(proposes(:like, category: 'product_question')).to include('outcome' => 'draft')
      expect(proposes(:reply)).to include('outcome' => 'draft')

      other = comes('Where is my order? Call me on 020 7946 0000', of: another_thread)
      expect(proposes(:reply, comment: other, category: 'order_question')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
      expect(proposes(:reply, comment: other)).to eq('outcome' => 'refused', 'reason' => 'not_offered')
    end

    it "gives the team a comment the agent named one of the team's, whatever else was done" do
      stub_graph(:post, "#{comment.external_id}/likes", { success: true })
      expect(proposes(:like, category: 'praise')).to include('outcome' => 'done')
      expect(proposes(:reply, category: 'complaint')).to eq('outcome' => 'refused', 'reason' => 'team_only')

      expect(finishes).to eq('open')
    end

    it 'keeps every action as a draft in the draft mode, and none in the mode of the team' do
      in_mode('spam', 'draft')
      in_mode('praise', 'team_only')

      expect(proposes(:hide, category: 'spam')).to include('outcome' => 'draft')
      expect(proposes(:like, category: 'praise')).to eq('outcome' => 'refused', 'reason' => 'team_only')
      expect(comment.reload).to be_visible
    end

    it 'gives no public answer to an order question or to personal data, in any mode' do
      in_mode('order_question', 'auto', automatic_replies: true)

      expect(proposes(:reply, category: 'order_question')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
      expect(proposes(:reply, category: 'personal_data')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
      expect(proposes(:hide, category: 'praise')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
    end

    it 'gives a topic switched off for the store to the team' do
      stub_ai_personas(body: { contract: 1, agents: [
                         { agent_id: 'chat-1', channel: 'chat', personas: [
                           { slug: 'orders', name: 'Orders', description: '', enabled: false, starts: false, switchable: true },
                           { slug: 'products', name: 'Products', description: '', enabled: true, starts: true, switchable: true }
                         ] }
                       ] })

      expect(proposes(:private_message, category: 'order_question')).to eq('outcome' => 'refused', 'reason' => 'topic_off')
      expect(finishes).to eq('open')
      expect(proposes(:reply, comment: comes('Is it oak?', of: another_thread), category: 'product_question')).to include('outcome' => 'draft')
    end
  end

  describe 'personal data and orders' do
    before { stub_private_messages }

    it 'answers a phone number privately and hides the comment after that' do
      stub_hiding
      comment.update!(text: 'Call me on 020 7946 0000')

      expect(proposes(:private_message, category: 'personal_data')).to include('outcome' => 'done')
      expect(proposes(:hide, category: 'personal_data')).to include('outcome' => 'done')
      expect(finishes).to eq('resolved')
      expect(sent_texts).to eq(["I am the AI assistant of Example Store.\n\nPlease write to us here."])
      expect(comment.reload).to be_hidden
    end

    it 'gives the team a comment hidden without a private message, and one still in public' do
      stub_hiding
      expect(proposes(:hide, category: 'personal_data')).to include('outcome' => 'done')
      expect(finishes).to eq('open')

      other = comes('Call me on 020 7946 0000', of: another_thread)
      expect(proposes(:private_message, comment: other, category: 'personal_data')).to include('outcome' => 'done')
      expect(finishes(other)).to eq('open')
    end

    it 'hides a phone number the agent noticed after it had named the comment something else' do
      stub_lamp
      confirm_lamp
      expect(proposes(:send_product)).to include('outcome' => 'done')

      stub_graph(:post, comment.external_id, graph_error(100, message: 'Not here'), status: 400)
      expect(proposes(:hide, category: 'personal_data')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
      expect(finishes).to eq('open')

      other = comes('I want one, call me on 020 7946 0000', of: another_thread)
      stub_hiding(other)
      expect(proposes(:send_product, comment: other)).to include('outcome' => 'done')
      expect(proposes(:hide, comment: other, category: 'personal_data')).to include('outcome' => 'done')
      expect(finishes(other)).to eq('resolved')
    end

    it 'keeps the private answer to an order question as a draft' do
      expect(proposes(:private_message, category: 'order_question')).to include('outcome' => 'draft')
      expect(finishes).to eq('open')
      expect(sent).to be_empty
    end

    it 'has no order, proposal, reply or card call in a conversation of comments' do
      base = "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}"
      headers = { 'api_access_token' => bot.access_token.token }
      calls = [[:post, 'reply', { content: 'Hello' }], [:get, 'orders'], [:post, 'proposals', { action_name: 'cancel_order' }], [:get, 'proposals/1'],
               [:post, 'proposals/1/execute'], [:get, 'tiktok/orders'], [:post, 'tiktok/cards', { type: 'product', product_id: '1' }]]
      calls.each do |verb, path, params|
        public_send(verb, "#{base}/#{path}", params: params, headers: headers, as: :json)
        expect([response.status, response.parsed_body['error']]).to eq([409, 'comment_conversation']), "#{verb} #{path}"
      end
      post "#{base}/labels", params: { add: ['inclamo_handover'] }, headers: headers, as: :json
      expect(response).to have_http_status(:ok)
      expect(conversation.messages.outgoing).to be_empty
    end
  end

  describe 'a text that may not be published' do
    it 'is refused with the reason, and the agent may write another' do
      { 'See www.example.com' => 'link_in_text', 'Write to help@example.com' => 'contact_in_text', 'About order 10045' => 'order_number_in_text' }.each do |text, reason|
        expect(proposes(:reply, text: text)).to eq('outcome' => 'refused', 'reason' => reason)
      end
      expect(proposes(:reply)).to include('outcome' => 'draft')
      expect(proposals.refused.pluck(:proposed_text)).to all(be_nil)
    end

    it 'is one the account published or keeps within seven days' do
      create(:inclamo_comment_proposal, :published, comment: create(:inclamo_comment, thread: another_thread), proposed_text: 'It is 49 pounds, and in stock!')

      expect(proposes(:reply)).to eq('outcome' => 'refused', 'reason' => 'repeated_text')

      proposals.done.update_all(created_at: 8.days.ago)
      expect(proposes(:reply)).to include('outcome' => 'draft')
    end
  end

  describe 'an automatic public reply' do
    before do
      in_mode('wants_to_buy', 'auto', automatic_replies: true)
      stub_publishing
    end

    it 'is published with the marker, as the agent, and leaves the conversation resolved' do
      expect(proposes(:reply)).to include('outcome' => 'done')
      expect(finishes).to eq('resolved')
      expect(published).to be_empty

      publish_waiting

      expect(published_texts).to eq(['It is 49 pounds and in stock. (AI assistant)'])
      message = conversation.messages.outgoing.first
      expect(message).to have_attributes(sender: bot, content: 'It is 49 pounds and in stock. (AI assistant)', status: 'sent')
      expect(message.content_attributes['inclamo_comment']).to eq('action_id' => proposals.last.id.to_s, 'from_draft' => false, 'conversation_id' => conversation.display_id)
      expect(proposals.last).to have_attributes(state: 'done', message: message)
      expect(conversation.reload).to be_resolved
      expect(comment.reload.reply_external_id).to be_present
    end

    it 'is the team\'s when the platform refuses it' do
      stub_graph(:post, "#{comment.external_id}/comments", graph_error(100, message: 'Not here'), status: 400)
      proposes(:reply)
      finishes

      publish_waiting

      expect(proposals.last).to have_attributes(state: 'failed', reason: 'platform_refused')
      expect(conversation.reload).to be_open
      expect(conversation.messages.outgoing.first).to be_failed
    end

    it 'is not published once the comment was deleted, hidden or answered' do
      others = Array.new(2) { comes('How much?', of: another_thread) }
      [comment, *others].each_with_index { |one, index| proposes(:reply, comment: one, text: "It is 49 pounds, #{%w[truly really surely][index]}.") }
      comment.deleted_by_author!
      others.first.update!(state: 'hidden')
      others.last.update!(reply_external_id: '18000000000099999')

      perform_enqueued_jobs(only: Inclamo::Comments::Agent::PublishReplyJob)

      expect(proposals.pluck(:state, :reason)).to eq([%w[withdrawn comment_deleted], %w[withdrawn comment_hidden], %w[withdrawn answered]])
      expect(Message.outgoing.where(inbox: store.inbox)).to be_empty
    end

    # What is published for each text the agent may write; each under a comment of its own.
    def published_for(*texts)
      texts.each_with_index do |text, index|
        one = index.zero? ? comment : comes('How much?', of: another_thread)
        stub_publishing(one)
        expect(proposes(:reply, comment: one, text: text)).to include('outcome' => 'done'), text
        travel(21.seconds)
        publish_waiting
      end
      published_texts
    end

    it 'ends with the marker whatever markdown the agent wrote' do
      texts = ["Yes, in stock.\n```", "Sizes ok\n~~~", "# Yes, we have it\n[x]: y", "In oak.\n\\`\\`\\`"]

      expect(published_for(*texts)).to eq(
        ['Yes, in stock. (AI assistant)', 'Sizes ok (AI assistant)', 'Yes, we have it (AI assistant)', "In oak.\n``` (AI assistant)"]
      )
      expect(proposals.first).to have_attributes(state: 'done', proposed_text: 'Yes, in stock.')
    end

    it 'is checked as it will be read, without its markdown' do
      { 'Your order **10045** is on its way' => 'order_number_in_text', 'Write to help@**example**.com' => 'contact_in_text', 'Call 020 **7946** 0000' => 'contact_in_text',
        'See example\\.com' => 'link_in_text', 'See example&#46;com' => 'link_in_text', '```' => nil }.each do |text, reason|
        expect(proposes(:reply, text: text)).to eq(reason ? { 'outcome' => 'refused', 'reason' => reason } : { 'error' => 'invalid_request' }), text
      end
    end

    describe 'whose moment comes after something changed' do
      before do
        proposes(:reply)
        expect(finishes).to eq('resolved')
      end

      def withdrawn(reason)
        publish_waiting

        expect(published).to be_empty
        expect(proposals.last).to have_attributes(state: 'withdrawn', reason: reason)
        expect(conversation.reload).to be_open
      end

      it 'is withdrawn when an administrator changed the mode of its category' do
        section(:put, 'agent/modes/wants_to_buy', user: administrator, mode: 'team_only')
        withdrawn('mode_changed')
      end

      it 'is withdrawn when automatic replies were turned off alone' do
        section(:put, 'agent/modes/wants_to_buy', user: administrator, automatic_replies: false)
        withdrawn('mode_changed')
      end

      it 'is withdrawn when the switch was turned off' do
        stub_ai_inbox_change
        expect(section(:put, 'agent', user: administrator, enabled: false)).to include('enabled' => false)
        withdrawn('switched_off')
      end

      it 'is withdrawn when a person took the conversation' do
        conversation.reload.update!(status: :open, assignee: agent)
        withdrawn('taken_over')
      end

      it 'is withdrawn when the person changed the comment' do
        travel(1.second)
        remote = Inclamo::Comments::Remote::Comment.new(external_id: comment.external_id, post_external_id: commented_post.external_id, author_id: commenter_id,
                                                        text: 'My order never came, a disgrace', written_at: comment.written_at)
        Inclamo::Comments::Receiving::Follow.seen(Inclamo::Comment.find(comment.id), remote)
        withdrawn('comment_edited')
      end

      it 'is withdrawn with a deleted conversation, and nothing is published under the next comment' do
        conversation.reload.destroy!
        expect(proposals.last).to have_attributes(state: 'withdrawn', proposed_text: nil)

        next_comment = comes('And in black?', of: Inclamo::Comments::Mapping.find_or_create_thread!(commented_post, author_id: commenter_id))
        stub_publishing(next_comment)
        publish_waiting

        expect(published).to be_empty
        stub_graph(:post, "#{next_comment.external_id}/likes", { success: true })
        proposes(:like, comment: next_comment, category: 'praise')
        expect(finishes(next_comment)).to eq('resolved')
      end
    end

    # What a person does there comes by the helpdesk's own calls.
    describe 'that waits while a person takes the conversation' do
      def person_calls(verb, path, **params)
        public_send(verb, "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}#{path}", params: params, headers: agent.create_new_auth_token, as: :json)
        expect(response).to have_http_status(:ok)
      end

      def nothing_leaves
        travel(1.minute)
        publish_waiting

        expect(published).to be_empty
        expect(proposals.replies.last).to have_attributes(state: 'withdrawn', reason: 'taken_over')
      end

      # The turn ends Open, since its private message met the limit.
      def left_open
        create(:inclamo_comment, thread: thread, private_message_state: 'sent', private_message_at: 1.hour.ago)
        expect(proposes(:private_message)).to eq('outcome' => 'refused', 'reason' => 'limit')
        expect(finishes).to eq('open')
      end

      it 'does not leave when they resolved it again before its moment' do
        proposes(:reply)
        expect(finishes).to eq('resolved')

        person_calls(:post, '/toggle_status', status: 'open')
        person_calls(:post, '/assignments', assignee_id: agent.id)
        person_calls(:post, '/toggle_status', status: 'resolved')

        nothing_leaves
        expect(conversation.reload).to be_resolved
      end

      it 'does not leave when they resolved it during the turn' do
        proposes(:reply)
        person_calls(:post, '/toggle_status', status: 'resolved')

        expect(finishes).to eq('resolved')
        nothing_leaves
      end

      it 'does not leave when the turn itself had left it open and they assign it to themselves' do
        proposes(:reply)
        left_open
        person_calls(:post, '/assignments', assignee_id: agent.id)

        nothing_leaves
      end

      it 'does not leave when they answer another comment there, in public or in private' do
        stub_private_messages
        proposes(:reply)
        left_open
        person_calls(:post, '/messages', content: 'We look into it', message_type: 'outgoing', content_attributes: { in_reply_to: said('And another thing').id })
        nothing_leaves
      end

      it 'does not leave when they write to the person privately' do
        stub_private_messages
        proposes(:reply)
        expect(finishes).to eq('resolved')
        section(:post, "items/#{comment.id}/private_message", private_text: 'We look into it')
        expect(response).to have_http_status(:created)

        nothing_leaves
      end

      it 'leaves all the same when they decide about a draft of the agent there, or write a private note' do
        in_mode('praise', 'draft')
        proposes(:reply)
        praise = comes('So nice')
        proposes(:like, comment: praise, category: 'praise')
        expect(proposals.pluck(:state)).to eq(%w[taken draft])
        expect(finishes(praise)).to eq('open')
        person_calls(:post, '/messages', content: 'Looks good', private: true)
        section(:post, "drafts/#{proposals.last.id}/reject")
        expect(conversation.reload).to be_resolved

        publish_waiting

        expect(published_texts).to eq(['It is 49 pounds and in stock. (AI assistant)'])
      end
    end

    it 'is not published once its conversation is deleted, though its message was written' do
      proposes(:reply)
      finishes
      perform_enqueued_jobs(only: Inclamo::Comments::Agent::PublishReplyJob)
      message = conversation.messages.outgoing.sole

      # Chatwoot deletes the messages later, in the background.
      conversation.reload.destroy!
      expect { SendReplyJob.perform_now(message.id) }.not_to raise_error

      expect(published).to be_empty
      expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'comment_deleted')
    end

    it 'is withdrawn when a person took the conversation during the turn, and not when its own turn left it open' do
      stub_private_messages
      create(:inclamo_comment, thread: thread, private_message_state: 'sent', private_message_at: 1.hour.ago)
      proposes(:reply)
      expect(proposes(:private_message)).to eq('outcome' => 'refused', 'reason' => 'limit')
      expect(finishes).to eq('open')

      other = comes('How much?', of: another_thread)
      proposes(:reply, comment: other, text: 'It costs 49 pounds.')
      other.thread.conversation.reload.open!
      expect(finishes(other)).to eq('open')
      travel(21.seconds)
      publish_waiting

      expect(published_texts).to eq(['It is 49 pounds and in stock. (AI assistant)'])
      expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'taken_over')
    end

    it 'leaves twenty seconds after the last one that left, also when the jobs come late' do
      others = Array.new(2) { comes('How much?', of: another_thread) }
      [comment, *others].each_with_index do |one, index|
        stub_publishing(one)
        proposes(:reply, comment: one, text: "It is 49 pounds, #{%w[truly really surely][index]}.")
      end

      travel(6.minutes)
      left = Array.new(4) do
        publish_waiting
        travel(20.seconds)
        published.size
      end

      expect(left).to eq([1, 2, 3, 3])
      expect(proposals.pluck(:state)).to all(eq('done'))
    end

    it 'keeps placeholders of the text as they are' do
      proposes(:reply, text: 'It is in stock, {{contact.first_name}}.')

      publish_waiting

      expect(published_texts).to eq(['It is in stock, {{contact.first_name}}. (AI assistant)'])
    end
  end

  describe 'the end of a turn' do
    it 'gives the conversation to the team when nothing was done' do
      expect(proposes(:send_product, product_id: '1', text: 'See www.example.com')).to include('outcome' => 'refused')
      expect(finishes).to eq('open')
      expect(finishes).to eq('open')
      expect([agent_calls(:get), response.status]).to eq([{ 'error' => 'no_comment' }, 404])
    end

    it 'leaves it Pending when the person wrote another comment during the turn' do
      stub_graph(:post, "#{comment.external_id}/likes", { success: true })
      proposes(:like, category: 'praise')
      later = comes('And is it in stock?')

      expect(finishes).to eq('pending')
      expect(agent_calls(:get)['comment']['id']).to eq(later.id.to_s)
      expect(proposes(:like, comment: comment, category: 'praise')).to eq('error' => 'no_comment')
      expect(proposes(:reply, comment: later, category: 'product_question')).to include('outcome' => 'draft')
      expect(finishes(later)).to eq('open')
    end

    it 'gives the agent the newest comment that waits, also one that came out of order' do
      stub_graph(:post, %r{likes}.source, { success: true })
      stub_graph(:post, "#{comment.external_id}/likes", { success: true })
      proposes(:like, category: 'praise')
      expect(finishes).to eq('resolved')

      earlier = comes('Is it oak?', at: comment.written_at - 1.minute)
      expect(conversation.reload).to be_pending

      expect(agent_calls(:get)['comment']['id']).to eq(earlier.id.to_s)
      comment.deleted_by_author!
      expect(agent_calls(:get)['comment']['id']).to eq(earlier.id.to_s)
      expect(proposes(:reply, comment: earlier, category: 'product_question')).to include('outcome' => 'draft')
      expect(finishes(earlier)).to eq('open')
    end

    it 'leaves the conversation with the team when something was done and a limit or a pause refused the rest' do
      stub_graph(:post, "#{comment.external_id}/likes", { success: true })
      proposes(:like, category: 'praise')
      Inclamo::Comments::Agent::Stops.blocked!(store)
      expect(proposes(:reply, category: 'praise')).to eq('outcome' => 'refused', 'reason' => 'paused')

      expect(finishes).to eq('open')
    end

    describe 'when something happens while the helpdesk decides' do
      before { stub_private_messages }

      def meanwhile
        allow(Inclamo::Comments::Agent::Topics).to receive(:off?) do
          yield
          false
        end
        proposes(:private_message)
      end

      it 'does nothing in a conversation a person took' do
        expect(meanwhile { Conversation.find(conversation.id).open! }).to eq('error' => 'conversation_not_pending', 'status' => 'open')
        expect([sent, proposals.to_a]).to all(be_empty)
      end

      it 'does nothing for a comment that was deleted, though a later one waits' do
        comes('And the shade?', at: 1.minute.from_now)

        expect(meanwhile { Inclamo::Comment.find(comment.id).deleted_by_author! }).to eq('error' => 'comment_deleted')
        expect(conversation.reload).to be_pending
        expect([sent, proposals.to_a]).to all(be_empty)
      end

      it 'does nothing in a category an administrator just gave to the team' do
        expect(meanwhile { in_mode('wants_to_buy', 'team_only') }).to eq('outcome' => 'refused', 'reason' => 'team_only')
        expect(sent).to be_empty
      end
    end

    it 'ends the comments the person wrote before the one it answered, and gives the team one that nothing was done with' do
      later = comes('So nice')
      stub_graph(:post, "#{later.external_id}/likes", { success: true })
      proposes(:like, comment: later, category: 'praise')

      expect(finishes(later)).to eq('open')
      expect(turn).to have_attributes(state: 'finished', result: 'open')
      expect(conversation.reload).to be_open
    end

    it 'resolves the conversation once each comment that waited had something done' do
      later = comes('Click my page')
      [comment, later].each { |one| stub_hiding(one) }
      proposes(:hide, comment: later, category: 'spam')
      proposes(:hide, category: 'spam')

      expect(finishes(later)).to eq('resolved')
      expect([comment, later].map { |one| one.reload.state }).to all(eq('hidden'))
    end

    it "says that the agent left a note for the team, which the comment's card points to" do
      noted = -> { section(:get, "conversations/#{conversation.display_id}/agent")['turn']['noted'] }
      written('From a colleague', private: true)
      expect(noted.call).to be(false)

      written('Category: complaint', sender: bot, private: true)
      expect(noted.call).to be(true)
    end

    it 'gives the team a comment without words, which nobody can tell a complaint from', :aggregate_failures do
      other = another_thread
      picture = create(:inclamo_comment, thread: other, text: nil, attachment_type: 'photo')
      given(picture)

      expect(other.conversation.reload).to be_open
      expect(Inclamo::CommentTurn.find_by(comment: picture)).to have_attributes(state: 'passed', result: 'no_text')
      expect(section(:get, "conversations/#{other.conversation.display_id}/agent")['turn']).to include('state' => 'passed', 'result' => 'no_text')
      expect(Inclamo::Comments::Agent::Stops.used(account.id, Inclamo::Comments::Agent::Stops::CEILINGS.first)).to eq(1)
    end

    it 'tells which comments of the thread still wait' do
      later = comes('And the shade?')
      waiting = -> { agent_calls(:get)['thread'].to_h { |one| one.values_at('text', 'waiting') } }
      expect(waiting.call).to eq('How much is the lamp?' => true, 'And the shade?' => true)

      in_mode('spam', 'auto')
      stub_hiding
      proposes(:hide, category: 'spam')
      expect(finishes).to eq('pending')
      expect(waiting.call).to eq(comment.text => false, later.text => true)
    end

    it 'leaves a conversation that a person took' do
      written('I can help')

      expect(proposes(:reply)).to eq('error' => 'conversation_not_pending', 'status' => 'open')
      expect(response).to have_http_status(:conflict)
      expect(finishes).to eq('open')
      expect(comes('And the shade?').then { |one| Inclamo::CommentTurn.exists?(comment: one) }).to be(false)
      expect(conversation.reload).to be_open
    end

    it 'is refused for another conversation\'s comment and a malformed call' do
      foreign = comes('Mine', of: another_thread)

      agent_calls(:post, 'finish', { comment_id: foreign.id.to_s })
      expect(response).to have_http_status(:not_found)
      [{ category: 'nonsense' }, { language: 'english please' }, { text: ' ' }, { comment_id: 'x' }].each do |wrong|
        expect(proposes(:reply, **wrong)).to eq('error' => 'invalid_request'), wrong.to_s
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(proposes(:private_message, introduction: '')).to eq('error' => 'invalid_request')
      expect(proposes(:send_product, product_id: 'lamp')).to eq('error' => 'invalid_request')
    end
  end

  describe 'what the platform or the store does not do' do
    it 'is told as unavailable when it is not known what happened, and is not tried again' do
      stub_graph_silence(:post, "#{MetaCommentsStubs::PAGE_ID}/messages")

      expect(proposes(:private_message)).to eq('error' => 'platform_unavailable')
      expect(response).to have_http_status(:bad_gateway)
      expect(proposals.last).to be_unknown
      expect(proposes(:private_message)).to eq('error' => 'platform_unavailable')
      expect(finishes).to eq('open')
    end

    it 'is refused when the platform or the time forbids it' do
      stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", graph_error(10_903, message: 'This user cannot reply'), status: 400)
      expect(proposes(:private_message)).to eq('outcome' => 'refused', 'reason' => 'not_offered')

      comment.update!(written_at: 8.days.ago)
      expect(proposes(:private_message)).to eq('outcome' => 'refused', 'reason' => 'too_late')
      comment.update!(state: 'hidden')
      expect(proposes(:reply)).to eq('outcome' => 'refused', 'reason' => 'comment_hidden')
      comment.deleted_by_author!
      expect([proposes(:reply), response.status]).to eq([{ 'error' => 'comment_deleted' }, 410])
    end

    describe 'under a hidden comment of Instagram' do
      let(:platform) { 'instagram' }
      let(:above) { create(:inclamo_comment, thread: another_thread, external_id: '18000000000000077') }

      before { comment.update!(parent_external_id: above.external_id) }

      it 'gets no public reply' do
        above.hidden!

        expect(agent_calls(:get)['allowed']).to include('reply' => false, 'like' => false, 'hide' => true)
        expect(proposes(:reply)).to eq('outcome' => 'refused', 'reason' => 'comment_hidden')
      end

      it 'keeps a reply back whose moment comes after the one above was hidden, and names the person in one that leaves' do
        in_mode('wants_to_buy', 'auto', automatic_replies: true)
        second = comes('And the shade?', of: another_thread)
        second.update!(parent_external_id: above.external_id)
        stub_graph(:post, "#{above.external_id}/replies", { id: '18000000000000900' }, seen: published)
        proposes(:reply)
        publish_waiting
        expect(published_texts).to eq(['@Jamie Example It is 49 pounds and in stock. (AI assistant)'])

        proposes(:reply, comment: second, text: 'The shade is 9 pounds.')
        above.hidden!
        travel 21.seconds
        publish_waiting
        expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'comment_hidden')
        expect(published.size).to eq(1)
      end
    end

    it 'counts a comment that is hidden already as hidden' do
      comment.update!(state: 'hidden')

      expect(proposes(:hide, category: 'spam')).to include('outcome' => 'done')
      expect(finishes).to eq('resolved')
    end
  end

  describe 'the suggested product' do
    before { stub_lamp }

    it 'is shown to the agent and the team until a person confirms one' do
      body = agent_calls(:put, 'suggested-product', { product_id: '1', variant_id: '1' })

      expect(body['suggested_product']).to include('product_id' => lamp_id, 'variant_id' => 'gid://shopify/ProductVariant/1', 'title' => 'Desk lamp', 'available' => true)
      expect(agent_calls(:get)['post']).to include('product' => nil, 'suggested_product' => body['suggested_product'])
      expect(section(:get, "posts/#{commented_post.id}")['suggested_product']).to include('id' => lamp_id, 'title' => 'Desk lamp')
      expect(proposes(:send_product, product_id: '1')).to eq('outcome' => 'refused', 'reason' => 'no_product')

      confirm_lamp
      expect(section(:get, "posts/#{commented_post.id}")).to include('suggested_product' => nil, 'binding' => include('product' => include('id' => lamp_id)))
      expect(agent_calls(:put, 'suggested-product', { product_id: '1' })).to eq('error' => 'product_confirmed')
      expect(response).to have_http_status(:conflict)
    end

    it 'is one the store has' do
      stub_shopify(:product_by_id, data: { product: nil })

      expect([agent_calls(:put, 'suggested-product', { product_id: '9' }), response.status]).to eq([{ 'error' => 'product_not_found' }, 404])
      expect([agent_calls(:put, 'suggested-product', { product_id: 'x' }), response.status]).to eq([{ 'error' => 'product_not_found' }, 404])
    end
  end
end
