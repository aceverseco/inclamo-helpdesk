# frozen_string_literal: true

require_relative 'ai_service_stubs'
require_relative 'connected_comments'
require_relative 'shopify_stubs'

# The AI agent answering the comments of a connected Page or Instagram account
# (capability social-comments), on top of 'with a comment on a connected Page':
# the switch is on and `comment` has its turn. Everything is made up.
RSpec.shared_context 'with the AI agent in the comments' do
  include_context 'with a comment on a connected Page'
  include AiServiceStubs
  include ActiveJob::TestHelper

  let(:connection) { connect_ai_agent(account, [store.inbox]) }
  let(:bot) { AgentBot.find(connection.agent_bot_id) }
  let(:switch) { create(:inclamo_comment_agent, account: account, agent_bot: bot) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:turn) { Inclamo::CommentTurn.find_by(comment_id: comment.id) }
  let(:proposals) { Inclamo::CommentProposal.where(account_id: account.id).order(:id) }
  let(:lamp_id) { 'gid://shopify/Product/1' }

  # What the platform was asked to publish and to send.
  let(:published) { [] }
  let(:sent) { [] }

  before do
    resolve_ai_service_publicly
    stub_ai_personas
    switch
    given(comment)
  end

  # The comment is given to the agent, or passed over, as it is received.
  def given(comment)
    Inclamo::Comments::Agent::Turns.admit!(Inclamo::Comment.find(comment.id))
  end

  # The jobs that publish what was decided, those that wait for their moment too.
  def publish_waiting
    [Inclamo::Comments::Agent::PublishReplyJob, SendReplyJob].each { |job| perform_enqueued_jobs(only: job) }
  end

  # Another comment of a person, received like the first one.
  def comes(text, of: thread, at: Time.current)
    comment = create(:inclamo_comment, thread: of, text: text, written_at: at, external_id: "18000000000001#{Inclamo::Comment.maximum(:id).to_i}")
    given(comment)
    of.reload
    message = create(:message, account: account, inbox: of.conversation.inbox, conversation: of.conversation, message_type: :incoming,
                               sender: of.conversation.contact, content: text)
    comment.update!(message: message)
    comment
  end

  # Another person under the same post, or another one.
  def another_thread(post: commented_post)
    create(:inclamo_comment_thread, commented_post: post)
  end

  # --- the agent's calls ------------------------------------------------------

  def agent_calls(verb, path = nil, params = nil, conversation: self.conversation)
    url = ["/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}/comment", path].compact.join('/')
    public_send(verb, url, params: params, headers: { 'api_access_token' => bot.access_token.token }, as: :json)
    response.parsed_body
  end

  def proposes(action, comment: self.comment, category: 'wants_to_buy', language: 'en', **more)
    texts = { 'reply' => { text: 'It is 49 pounds and in stock.' }, 'private_message' => { text: 'Please write to us here.', introduction: 'I am the AI assistant of Example Store.' },
              'send_product' => { text: 'Here is the lamp.', introduction: 'I am the AI assistant of Example Store.', product_id: '1' } }
    body = { comment_id: comment.id.to_s, category: category, language: language, action: action.to_s }.merge(texts.fetch(action.to_s, {})).merge(more).compact
    agent_calls(:post, 'actions', body, conversation: comment.thread.conversation)
  end

  def finishes(comment = self.comment)
    agent_calls(:post, 'finish', { comment_id: comment.id.to_s }, conversation: comment.thread.conversation)['status']
  end

  def in_mode(category, mode, automatic_replies: false)
    create(:inclamo_comment_mode, account: account, category: category, mode: mode, automatic_replies: automatic_replies)
  end

  # --- the platform and the store ----------------------------------------------

  def stub_publishing(comment = self.comment, id: "18000000000009#{comment.id}")
    path = comment.platform == 'instagram' ? 'replies' : 'comments'
    stub_graph(:post, "#{comment.external_id}/#{path}", { id: id }, seen: published)
  end

  def stub_private_messages
    stub_graph(:post, "#{MetaCommentsStubs::PAGE_ID}/messages", { recipient_id: commenter_id, message_id: 'm_private_1' }, seen: sent)
  end

  def stub_hiding(comment = self.comment, seen: nil)
    stub_graph(:post, comment.external_id, { success: true }, seen: seen)
  end

  def published_texts
    published.map { |request| graph_form(request)['message'] }
  end

  def sent_texts
    sent.map { |request| JSON.parse(request.body).dig('message', 'text') }
  end

  def stub_lamp(id: lamp_id, title: 'Desk lamp', price: '49.00', available: true)
    create(:inclamo_shopify_connection, account: account, shop_currency: 'GBP') unless Inclamo::ShopifyConnection.exists?(account_id: account.id)
    number = id[/\d+\z/]
    stub_shopify(:product_by_id, data: { product: {
                   id: id, title: title, status: 'ACTIVE', onlineStoreUrl: 'https://shop.example.com/products/desk-lamp', featuredMedia: nil,
                   variants: { pageInfo: { hasNextPage: false },
                               nodes: [{ id: "gid://shopify/ProductVariant/#{number}", title: 'Default Title', sku: "LAMP-#{number}", price: price, availableForSale: available }] }
                 } })
    stub_shopify(:products_by_ids, data: { nodes: [{ id: id, title: title, status: 'ACTIVE', isGiftCard: false, featuredMedia: nil,
                                                     onlineStoreUrl: 'https://shop.example.com/products/desk-lamp' }] })
  end

  def confirm_lamp(post = commented_post)
    bind_publication(account, post.external_id, source_id: post.comment_account.external_id, network: post.platform, product_gid: lamp_id, updated_by: agent)
  end

  def unbind_lamp
    Inclamo::MetaPostBinding.find_by!(product_gid: lamp_id).update!(product_gid: nil)
  end

  # A member's or an administrator's call of the section.
  def section(verb, path, user: agent, **params)
    public_send(verb, "/api/v1/accounts/#{account.id}/inclamo/comments/#{path}", params: params, headers: user.create_new_auth_token, as: (:json unless verb == :get))
    response.parsed_body
  end
end
