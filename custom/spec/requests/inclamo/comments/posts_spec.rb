# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The posts with their counters, the conversations under one and the card
# beside a conversation (capability social-comments). Every name and text is
# made up.
RSpec.describe 'The posts of the Comments section' do
  include MetaCommentsStubs

  let(:comment_account) { create(:inclamo_comment_account, :with_inbox) }
  let(:account) { comment_account.account }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:root) { "/api/v1/accounts/#{account.id}/inclamo/comments" }

  around { |example| with_comments_on { example.run } }
  before { create(:inbox_member, inbox: comment_account.inbox, user: agent) }

  def post_of(owner = comment_account, **attributes)
    create(:inclamo_comment_post, comment_account: owner, **attributes)
  end

  def commented(post, **attributes)
    create(:inclamo_comment, thread: create(:inclamo_comment_thread, commented_post: post), **attributes)
  end

  def answer(path, user: agent, **params)
    get "#{root}/#{path}", params: params, headers: user.create_new_auth_token
    response.parsed_body
  end

  # How many queries the block makes.
  def queries
    seen = 0
    counting = ActiveSupport::Notifications.subscribe('sql.active_record') do |*, payload|
      seen += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION])
    end
    yield
    seen
  ensure
    ActiveSupport::Notifications.unsubscribe(counting)
  end

  describe 'the list' do
    it 'shows a post with the ad mark and what waits, was received, is hidden and is only counted' do
      post = post_of(ad: true, preview_url: 'https://images.example.com/lamp.jpg')
      commented(post)
      handled = commented(post, state: 'hidden')
      handled.thread.conversation.resolved!
      create(:inclamo_comment, thread: handled.thread, state: 'deleted_by_author', text: nil)
      create(:inclamo_comment, :own, thread: handled.thread)
      create(:inclamo_comment, :counted_only, post: post)

      expect(answer('posts')['posts'].sole)
        .to include('id' => post.id, 'platform' => 'facebook', 'ad' => true, 'caption' => 'Our new desk lamp', 'preview_url' => 'https://images.example.com/lamp.jpg',
                    'binding' => include('product' => nil, 'url' => nil, 'revision' => 0), 'counts' => { 'waiting' => 1, 'received' => 2, 'hidden' => 1, 'older' => 1 })
    end

    it 'leaves out a post nobody commented' do
      create(:inclamo_comment, :own, thread: nil, post: post_of)

      expect(answer('posts')).to eq('posts' => [], 'page' => { 'has_more' => false, 'cursor' => nil })
    end

    it 'goes from the most recently active to the one without a time, page by page' do
      stub_const('Inclamo::Comments::PostList::PAGE', 2)
      now = Time.current
      posts = [now, now, 1.hour.ago, nil].map { |time| post_of(active_at: time) }
      posts.each { |post| create(:inclamo_comment, :counted_only, post: post) }

      first = answer('posts')
      second = answer('posts', after: first['page']['cursor'])

      expect(first['posts'].pluck('id')).to eq([posts[1].id, posts[0].id])
      expect(first['page']).to include('has_more' => true)
      expect(second['posts'].pluck('id')).to eq([posts[2].id, posts[3].id])
      expect(second['page']).to eq('has_more' => false, 'cursor' => nil)
      ["1'; --", '2026-99-99T99:99:99.000000Z_1'].each do |cursor|
        expect(answer('posts', after: cursor)['posts'].pluck('id')).to eq([posts[1].id, posts[0].id])
      end
    end

    it 'counts any number of posts with the same number of queries' do
      commented(post_of)
      answer('posts')
      few = queries { answer('posts') }
      6.times { bind_publication(account, commented(post_of).post.external_id, source_id: comment_account.external_id, url: 'https://example.com/lamp') }

      expect(queries { answer('posts') }).to eq(few)
      expect(response.parsed_body['posts'].size).to eq(7)
    end

    it 'can be of one account or one platform' do
      other = create(:inclamo_comment_account, :instagram, :with_inbox, account: account)
      create(:inbox_member, inbox: other.inbox, user: agent)
      facebook = commented(post_of).post
      instagram = commented(post_of(other)).post

      expect(answer('posts')['posts'].pluck('id')).to contain_exactly(facebook.id, instagram.id)
      expect(answer('posts', platform: 'instagram')['posts'].pluck('id')).to eq([instagram.id])
      expect(answer('posts', comment_account_id: comment_account.id)['posts'].pluck('id')).to eq([facebook.id])
    end

    it "is of the member's inboxes only" do
      post = commented(post_of).post
      stranger = create(:user, account: account, role: :agent)
      elsewhere = commented(create(:inclamo_comment_post)).post

      expect(answer('posts', user: stranger)['posts']).to eq([])
      expect(answer('waiting', user: stranger)).to eq('waiting' => 0)
      ["posts/#{post.id}", "posts/#{post.id}/conversations"].each do |path|
        answer(path, user: stranger)
        expect(response).to have_http_status(:not_found), path
      end
      answer("posts/#{elsewhere.id}", user: administrator)
      expect(response).to have_http_status(:not_found)
    end

    it 'counts what waits for a person across the posts' do
      commented(post_of)
      commented(post_of)
      commented(post_of).thread.conversation.resolved!
      create(:conversation, account: account)

      expect(answer('waiting')).to eq('waiting' => 2)
      expect(answer('waiting', user: administrator)).to eq('waiting' => 2)
    end
  end

  it 'answers one post with its counters' do
    post = commented(post_of).post
    expect(answer("posts/#{post.id}")).to include('id' => post.id, 'counts' => { 'waiting' => 1, 'received' => 1, 'hidden' => 0, 'older' => 0 })
  end

  describe 'the conversations under a post' do
    let(:post) { post_of }

    it 'are one per commenter, the one with the newest comment first' do
      early = commented(post, written_at: 3.hours.ago, text: 'Is it in stock?')
      create(:inclamo_comment, thread: early.thread, written_at: 2.hours.ago, text: 'And in blue?')
      late = commented(post, written_at: 1.hour.ago)
      late.thread.conversation.update!(assignee: agent)
      commented(post_of)

      conversations = answer("posts/#{post.id}/conversations")['conversations']

      expect(conversations.pluck('id')).to eq([late, early].map { |comment| comment.thread.conversation.display_id })
      expect(conversations.first).to include('status' => 'open', 'assignee' => { 'id' => agent.id, 'name' => agent.name },
                                             'commenter' => include('name' => 'Jamie Example'))
      expect(conversations.last).to include('comments' => 2, 'hidden' => 0, 'assignee' => nil,
                                            'last_comment' => include('text' => 'And in blue?', 'state' => 'visible'))
    end

    it 'can be those with a hidden comment, with the newest hidden one' do
      spam = commented(post, state: 'hidden', text: 'Buy followers', written_at: 2.hours.ago)
      create(:inclamo_comment, thread: spam.thread, text: 'Hello?')
      commented(post)

      conversations = answer("posts/#{post.id}/conversations", filter: 'hidden')['conversations']

      expect(conversations.sole).to include('comments' => 2, 'hidden' => 1)
      expect(conversations.sole['last_comment']).to include('id' => spam.id, 'text' => 'Buy followers', 'actions' => include('show'))
    end

    it 'go on page by page, never with a query per conversation' do
      stub_const('Inclamo::Comments::ConversationList::PAGE', 2)
      ids = Array.new(3) { |n| commented(post, written_at: (n + 1).hours.ago).thread.conversation.display_id }

      first = answer("posts/#{post.id}/conversations")
      expect(first['conversations'].pluck('id')).to eq(ids.first(2))
      expect(answer("posts/#{post.id}/conversations", after: first['page']['cursor'])['conversations'].pluck('id')).to eq(ids.last(1))

      stub_const('Inclamo::Comments::ConversationList::PAGE', 1)
      few = queries { answer("posts/#{post.id}/conversations") }
      stub_const('Inclamo::Comments::ConversationList::PAGE', 3)
      expect(queries { answer("posts/#{post.id}/conversations") }).to eq(few)
      expect(response.parsed_body['conversations'].size).to eq(3)
    end

    it 'leave out one that somebody deleted' do
      thread = commented(post).thread
      thread.conversation.destroy!

      expect(answer("posts/#{post.id}/conversations")['conversations']).to eq([])
    end
  end

  describe 'the card' do
    let(:post) { post_of }
    let(:comment) { commented(post, written_at: 2.hours.ago) }
    let(:conversation) { comment.thread.conversation }

    def card(user: agent)
      answer("conversations/#{conversation.display_id}/card", user: user)
    end

    it "holds the post, the commenter's comments with the store's replies, oldest first, and what may be done" do
      reply = create(:inclamo_comment, :own, thread: comment.thread, written_at: 1.hour.ago)
      create(:inclamo_comment, :counted_only, post: post)
      commented(post)

      body = card

      expect(body['post']).to include('id' => post.id, 'permalink' => 'https://www.facebook.com/example/posts/1', 'counts' => include('older' => 1))
      expect(body['comments'].pluck('id')).to eq([comment.id, reply.id])
      expect(body['comments'].first['actions']).to eq(%w[public_reply private_message hide like delete])
      expect(body['comments'].last).to include('own' => true, 'actions' => ['delete'])
      expect(body['private_message']).to eq('text_limit' => 2_000, 'text_unit' => 'characters')
    end

    it "has the platform's own limits and refusals" do
      hidden = commented(post_of(create(:inclamo_comment_account, :instagram, :with_inbox, account: account)), state: 'hidden')
      body = answer("conversations/#{hidden.thread.conversation.display_id}/card", user: administrator)

      expect(body['private_message']).to eq('text_limit' => 1_000, 'text_unit' => 'bytes')
      expect(body['comments'].sole['refusals']).to include('public_reply' => include('code' => 'comment_hidden'))
    end

    it 'is refused for another kind of conversation and for a member who may not see it' do
      other = create(:conversation, account: account)
      expect(answer("conversations/#{other.display_id}/card", user: administrator)).to include('error' => 'not_comments')
      expect(response).to have_http_status(:conflict)

      card(user: create(:user, account: account, role: :agent))
      expect(response).to have_http_status(:unauthorized)

      with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: nil) { card(user: administrator) }
      expect(response).to have_http_status(:not_found)
    end
  end
end
