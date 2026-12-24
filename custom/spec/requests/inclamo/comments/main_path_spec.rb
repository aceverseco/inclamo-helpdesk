# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

# A comment's whole way through the section, by the addresses Meta and the
# dashboard call (docs/behavior/social-comments/spec.md). Every id, name and
# text is made up.
RSpec.describe 'A comment from the platform to its answer' do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:page_inbox) { connect_page(account).tap { |inbox| create(:inbox_member, inbox: inbox, user: agent) } }
  let(:sent) { [] }

  around { |example| with_comments_on { example.run } }

  before do
    stub_instagram_name
    perform_enqueued_jobs(only: Inclamo::Comments::SyncInboxJob) { set_up_everything(page_inbox) }
    travel 1.minute
    allow(Messages::SendEmailNotificationService).to receive(:new).and_return(instance_double(Messages::SendEmailNotificationService, perform: true))
  end

  # --- what the dashboard asks ------------------------------------------------

  def call(verb, path, **params)
    public_send(verb, "/api/v1/accounts/#{account.id}/#{path}", params: params, headers: agent.create_new_auth_token, as: (:json unless verb == :get))
    expect(response.status).to be_between(200, 201), "#{verb} #{path}: #{response.status} #{response.body}"
    response.parsed_body
  end

  def comments(verb, path, **)
    call(verb, "inclamo/comments/#{path}", **)
  end

  # What a conversation shows, oldest first.
  def shown(conversation_id)
    call(:get, "conversations/#{conversation_id}/messages")['payload'].map { |message| [message['message_type'], message['content']] }
  end

  def card(conversation_id)
    comments(:get, "conversations/#{conversation_id}/card")
  end

  # The team member's reply, as the reply box sends it, with the send job after it.
  def reply(conversation_id, text)
    perform_enqueued_jobs(only: SendReplyJob) { call(:post, "conversations/#{conversation_id}/messages", content: text) }
  end

  describe 'under a post of a Facebook Page, told by its webhook' do
    let(:post_id) { "#{page_id}_10" }
    let(:jamie) { { id: '5000000000000001', name: 'Jamie Example' } }
    let(:lamp) { 'gid://shopify/Product/1' }

    before do
      stub_graph(:get, post_id, { id: post_id, message: 'Our new desk lamp', created_time: 2.hours.ago.iso8601, is_published: true,
                                  permalink_url: 'https://www.facebook.com/example/posts/10' })
      create(:inclamo_shopify_connection, account: account, shop_currency: 'GBP')
      stub_shopify(:product_by_id, data: { product: {
                     id: lamp, title: 'Desk lamp', status: 'ACTIVE', onlineStoreUrl: 'https://shop.example.com/products/desk-lamp', featuredMedia: nil,
                     variants: { pageInfo: { hasNextPage: false },
                                 nodes: [{ id: 'gid://shopify/ProductVariant/1', title: 'Default Title', sku: 'L', price: '49.00', availableForSale: true }] }
                   } })
      stub_shopify(:products_by_ids, data: { nodes: [{ id: lamp, title: 'Desk lamp', status: 'ACTIVE', isGiftCard: false, featuredMedia: nil,
                                                       onlineStoreUrl: 'https://shop.example.com/products/desk-lamp' }] })
    end

    # Meta's signed call, and the jobs behind it.
    def meta_sends(entry)
      body = { object: 'page', entry: [{ id: page_id, time: Time.current.to_i }.merge(entry)] }.to_json
      signature = "sha1=#{OpenSSL::HMAC.hexdigest('SHA1', MetaCommentsStubs::META_APP_SECRET, body)}"
      perform_enqueued_jobs(only: [Inclamo::Comments::EventsJob, Webhooks::FacebookEventsJob]) do
        post '/bot', params: body, headers: { 'CONTENT_TYPE' => 'application/json', 'HTTP_X_HUB_SIGNATURE' => signature }
      end
      expect(response).to have_http_status(:ok)
    end

    def feed(verb, id, from: jamie, parent: post_id, **more)
      { changes: [{ field: 'feed', value: { item: 'comment', verb: verb, comment_id: id, post_id: post_id, parent_id: parent, from: from,
                                            created_time: 5.seconds.ago.to_i, post: { is_published: true } }.merge(more) }] }
    end

    it 'is shown under its post, answered in public and with a product in private, goes on in Messenger, and is erased with its author' do
      meta_sends(feed('add', '10_1', message: 'How much is the lamp?'))

      # The section: the post, the commenter under it, and the card beside the conversation.
      post = comments(:get, 'posts')['posts'].sole
      expect(post).to include('caption' => 'Our new desk lamp', 'platform' => 'facebook', 'binding' => include('product' => nil, 'revision' => 0))
      expect(post['counts']).to include('waiting' => 1, 'received' => 1)
      expect(comments(:get, 'waiting')).to eq('waiting' => 1)
      commenter = comments(:get, "posts/#{post['id']}/conversations")['conversations'].sole
      expect(commenter).to include('status' => 'open', 'commenter' => include('name' => 'Jamie Example'),
                                   'last_comment' => include('text' => 'How much is the lamp?'))
      public_id = commenter['id']
      expect(call(:get, "conversations/#{public_id}")['custom_attributes']).to eq('inclamo_channel' => 'facebook_comment')
      comment = card(public_id)['comments'].sole
      expect(comment['actions']).to eq(%w[public_reply private_message hide like delete])

      # The public reply, once under the post, and once here whatever Meta tells of it.
      stub_graph(:post, '10_1/comments', { id: '10_2' }, seen: sent)
      reply(public_id, 'It is **49 pounds**, we wrote to you')
      meta_sends(feed('add', '10_2', from: { id: page_id, name: 'Example Store' }, parent: '10_1', message: 'It is 49 pounds, we wrote to you'))
      expect(sent.map { |request| graph_form(request) }).to eq([{ 'message' => 'It is 49 pounds, we wrote to you' }])
      expect(shown(public_id)).to eq([[0, 'How much is the lamp?'], [1, 'It is **49 pounds**, we wrote to you']])
      expect(card(public_id)['comments'].map { |one| one.values_at('external_id', 'own', 'reply_external_id') }).to eq([['10_1', false, '10_2'], ['10_2', true, nil]])

      # The post's product, and the private message with it.
      comments(:put, "posts/#{post['id']}/product", product_id: lamp, revision: 0)
      expect(card(public_id)['post']['binding']).to include('product' => include('id' => lamp, 'title' => 'Desk lamp'), 'updated_by' => include('name' => agent.available_name))
      draft = comments(:get, "items/#{comment['id']}/private_message/draft", product_id: lamp)
      expect(draft).to include('text' => 'Hello! Here is the product you asked about: Desk lamp, £49.00.', 'link' => 'https://shop.example.com/products/desk-lamp')
      stub_graph(:post, "#{page_id}/messages", { recipient_id: jamie[:id], message_id: 'm_1' }, seen: sent)
      answer = comments(:post, "items/#{comment['id']}/private_message", private_text: draft['text'], product_id: lamp)
      marks = "utm_source=facebook&utm_medium=comment_dm&utm_campaign=inclamo_comments&utm_content=#{answer['action']['id']}"
      private_text = "#{draft['text']}\nhttps://shop.example.com/products/desk-lamp?#{marks}"
      expect(JSON.parse(sent.last.body)).to eq('recipient' => { 'comment_id' => '10_1' }, 'message' => { 'text' => private_text })
      expect(answer['comment']['private_message']).to include('state' => 'sent')
      expect(answer['comment']['refusals']['private_message']).to include('code' => 'private_message_sent')

      # The person answers in Messenger: one conversation, and each opens the other.
      travel 1.minute
      direct_id = answer['comment']['private_message']['conversation_id']
      stub_request(:get, %r{\A#{MetaCommentsStubs::GRAPH}/#{jamie[:id]}\?}).to_return(status: 200, body: { first_name: 'Jamie', id: jamie[:id] }.to_json)
      meta_sends(messaging: [{ sender: { id: jamie[:id] }, recipient: { id: page_id }, timestamp: 1, message: { mid: 'm_2', text: 'I take it' } }])
      expect(shown(direct_id)).to eq([[1, private_text], [0, 'I take it']])
      expect(call(:get, "conversations/#{direct_id}")).to include('inbox_id' => page_inbox.id,
                                                                  'additional_attributes' => include('inclamo_comment_conversation' => public_id))

      # Its author deletes the comment: the text is nowhere in the helpdesk.
      meta_sends(feed('remove', '10_1'))
      expect(shown(public_id)).to eq([[0, 'Comment deleted'], [1, 'It is **49 pounds**, we wrote to you']])
      expect(card(public_id)['comments'].first).to include('state' => 'deleted_by_author', 'text' => nil, 'actions' => [])
      expect(comments(:get, "posts/#{post['id']}")['counts']).to include('received' => 0)
      kept = [Message.pluck(:content, :processed_message_content), Inclamo::Comment.pluck(:text), Inclamo::CommentAction.pluck(:content)].flatten
      expect(kept.compact.grep(/How much/)).to be_empty
      expect(sent.size).to eq(2)
    end
  end

  describe 'under a post on Instagram, read by the polls' do
    let(:media_id) { '17900000000000001' }
    let(:comment_id) { '18000000000000001' }
    let(:robin) { { id: '6000000000000001', username: 'robin.example' } }

    before do
      stub_graph(:get, "#{instagram_id}/media", { data: [{ id: media_id, caption: 'A quiet corner', media_type: 'IMAGE', media_product_type: 'FEED',
                                                           timestamp: 1.day.ago.iso8601, permalink: 'https://www.instagram.com/p/example/',
                                                           comments_count: 1 }] })
    end

    def under_the_post(*found)
      stub_graph(:get, "#{media_id}/comments", { data: found })
      travel 10.minutes
      perform_enqueued_jobs(only: Inclamo::Comments::PollAccountJob) { Inclamo::Comments::PollJob.perform_now }
    end

    def written(**more)
      instagram_comment(id: comment_id, from: robin, timestamp: @written_at.iso8601, **more)
    end

    it 'is answered, the reply whose answer was lost is found by the next poll, and the store hides and deletes it' do
      @written_at = 3.minutes.from_now
      stub_graph(:get, page_id, {})
      stub_graph(:get, "#{page_id}/published_posts", { data: [] })
      under_the_post(written)
      public_id = comments(:get, 'posts', platform: 'instagram')['posts'].sole.then { |post| comments(:get, "posts/#{post['id']}/conversations")['conversations'].sole['id'] }
      expect(shown(public_id)).to eq([[0, 'Is it in stock?']])

      # Instagram publishes the reply and its answer never comes.
      lost = stub_request(:post, %r{/#{comment_id}/replies\?}).to_timeout
      reply(public_id, 'Yes, five are left')
      message = call(:get, "conversations/#{public_id}/messages")['payload'].last
      expect(message).to include('status' => 'failed', 'content_attributes' => include('external_error' => include('it is not known whether')))

      ours = { id: '18000000000000002', text: 'Yes, five are left', from: { id: instagram_id, username: 'example.store' }, timestamp: Time.current.iso8601 }
      under_the_post(written(replies: { data: [instagram_comment(**ours)] }))
      expect(call(:get, "conversations/#{public_id}/messages")['payload'].map { |one| one.values_at('content', 'status', 'source_id') })
        .to eq([['Is it in stock?', 'sent', comment_id], ['Yes, five are left', 'sent', '18000000000000002']])

      # Retry of what is published publishes nothing.
      perform_enqueued_jobs(only: SendReplyJob) { call(:post, "conversations/#{public_id}/messages/#{message['id']}/retry") }
      expect(lost).to have_been_requested.once

      item = "items/#{card(public_id)['comments'].first['id']}"
      stub_graph(:post, comment_id, { success: true })
      expect(comments(:post, "#{item}/hide")['comment']).to include('state' => 'hidden', 'actions' => %w[private_message show delete])
      hidden = comments(:get, "posts/#{card(public_id)['post']['id']}/conversations", filter: 'hidden')['conversations']
      expect(hidden.pluck('id')).to eq([public_id])

      stub_graph(:delete, comment_id, { success: true })
      expect(comments(:delete, item)['comment']).to include('state' => 'deleted_by_store', 'text' => 'Is it in stock?')
      expect(shown(public_id).first).to eq([0, "Is it in stock?\n\n(Deleted by the store)"])
    end
  end
end
