# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The AI agent and the comments under TikTok videos together, from TikTok's event
# to the reply TikTok shows, or does not (docs/behavior/social-comments/agent.md).
RSpec.describe 'The AI agent under a TikTok video' do
  include_context 'with the AI agent in the comments'
  include TiktokCommentsStubs

  around { |example| with_tiktok_comments { example.run } }

  let(:platform) { 'tiktok' }
  let(:store) { connect_tiktok(account) }
  let(:commented_post) { create(:inclamo_comment_post, comment_account: store, external_id: TiktokCommentsStubs::VIDEO_ID, media_type: 'VIDEO') }
  let(:commenter_id) { TiktokCommentsStubs::COMMENTER_ID }
  let(:comment) { create(:inclamo_comment, thread: thread, external_id: '7310000000000000001', message: said('How much is the lamp?')) }
  let(:hidden) { [] }
  let(:stops) { Inclamo::CommentAgentStop.where(account_id: account.id) }

  before do
    stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video))
    stub_tiktok(:post, 'business/comment/hide', seen: hidden)
    # Each reply gets the next id.
    stub_tiktok(:post, 'business/comment/reply/create', seen: published) { { comment_id: reply_id(published.size) } }
  end

  after { travel_back }

  def reply_id(number = 1)
    "732000000000000000#{number}"
  end

  def own(number = 1)
    Inclamo::Comment.known('tiktok', reply_id(number))
  end

  def answered_automatically
    in_mode('wants_to_buy', 'auto', automatic_replies: true)
  end

  def published_on_tiktok
    published.map { |request| tiktok_json(request) }
  end

  def check_after(time)
    travel time
    Inclamo::Comments::Tiktok::SuppressedRepliesJob.perform_now
  end

  # TikTok's webhook brings the comment of another person, and its job runs.
  def received(id, text)
    stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(id: id, text: text, unique_identifier: "+person#{id}", at: 1.minute.ago)))
    body = tiktok_event('insert', comment_id: id).to_json
    perform_enqueued_jobs(only: Inclamo::Comments::EventsJob) do
      post '/inclamo/comments/tiktok/webhook', params: body, headers: { 'CONTENT_TYPE' => 'application/json', 'TikTok-Signature' => signed_tiktok(body) }
    end
    expect(response).to have_http_status(:ok)
    Inclamo::Comment.known('tiktok', id)
  end

  it "answers a comment of TikTok's event in public, with the marker, once TikTok shows it" do
    answered_automatically
    store.update!(where_to_buy: 'basket')
    asked = received('7310000000000000021', 'Is it in stock?')
    expect(asked.thread.conversation).to be_pending

    read = agent_calls(:get, conversation: asked.thread.conversation)
    expect(read).to include('platform' => 'tiktok', 'where_to_buy' => 'basket',
                            'allowed' => { 'reply' => true, 'send_product' => false, 'private_message' => false, 'hide' => true, 'like' => true })
    expect(read['post']).to include('kind' => 'video')
    expect(read['comment']).to include('id' => asked.id.to_s, 'text' => 'Is it in stock?')

    expect(proposes(:reply, comment: asked, text: 'It is 49 pounds, tap the basket on the video.')).to include('outcome' => 'done')
    expect(finishes(asked)).to eq('resolved')
    publish_waiting

    expect(published_on_tiktok.sole).to include('video_id' => TiktokCommentsStubs::VIDEO_ID, 'comment_id' => asked.external_id,
                                                'text' => 'It is 49 pounds, tap the basket on the video. (AI assistant)')
    expect(own).to have_attributes(own: true, thread: asked.thread, message: have_attributes(sender: bot, status: 'sent'))

    deliver_tiktok('set_to_public', comment_id: reply_id, parent: asked.external_id)
    check_after 20.minutes
    expect(proposals.last).to have_attributes(state: 'done', suppressed_at: nil)
    expect(asked.thread.conversation.reload).to be_resolved
  end

  it 'says in the history which channel it is' do
    get "/api/v1/accounts/#{account.id}/inclamo/ai/conversations/#{conversation.display_id}/messages", headers: { 'api_access_token' => bot.access_token.token }

    expect(response.parsed_body).to include('channel' => 'tiktok_comment')
  end

  it 'offers and drafts no private message: an order question is the team\'s' do
    expect(proposes(:private_message, category: 'order_question')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
    expect(finishes).to eq('open')
    expect(published).to be_empty
  end

  it 'hides personal data and shows the comment to the team, since nobody can write to the person' do
    expect(proposes(:private_message, category: 'personal_data')).to include('reason' => 'not_offered')
    expect(proposes(:hide, category: 'personal_data')).to include('outcome' => 'done')
    expect(finishes).to eq('open')

    expect(tiktok_json(hidden.sole)).to include('comment_id' => comment.external_id, 'action' => 'HIDE')
    expect(comment.reload).to be_hidden
  end

  it 'answers no comment that only friends of its author see' do
    deliver_tiktok('set_to_friends_only', at: Time.current)

    expect(agent_calls(:get)['allowed']).to include('reply' => false)
    expect(proposes(:reply)).to eq('outcome' => 'refused', 'reason' => 'comment_hidden')
  end

  it 'does not offer what the sign-in gives no permission for' do
    stub_tiktok(:post, 'business/comment/like', {}, code: 40_001)

    expect(proposes(:like, category: 'praise')).to eq('outcome' => 'refused', 'reason' => 'not_offered')
  end

  describe 'a text that is too long only with its marker' do
    let(:marker) { ' (AI assistant)' }
    let(:longest) { 'a' * (1200 - marker.length) }

    it 'is refused before it is kept or published' do
      answered_automatically

      expect(proposes(:reply, text: "#{longest}a")).to eq('outcome' => 'refused', 'reason' => 'text_too_long')
      expect(proposes(:reply, text: longest)).to include('outcome' => 'done')
      publish_waiting

      expect(published_on_tiktok.sole['text']).to eq(longest + marker)
    end

    it 'is refused as an edited draft, which waits on' do
      expect(proposes(:reply)).to include('outcome' => 'draft')
      finishes
      expect(section(:get, 'drafts')['drafts'].sole).to include('text_limit' => longest.length, 'text_unit' => 'utf16')

      expect(section(:post, "drafts/#{proposals.last.id}/send", text: "#{longest}a")['error']).to eq('text_too_long')
      expect(proposals.last).to have_attributes(state: 'draft', sent_text: nil)

      expect(section(:post, "drafts/#{proposals.last.id}/send", text: longest)).to include('state' => 'taken')
      publish_waiting
      expect(published_on_tiktok.sole['text']).to eq(longest + marker)
      expect(conversation.reload).to be_resolved
    end
  end

  describe 'replies TikTok does not show' do
    let(:others) { Array.new(2) { comes('How much?', of: another_thread) } }

    before do
      answered_automatically
      [comment, *others].each_with_index do |one, index|
        expect(proposes(:reply, comment: one, text: "It is 49 pounds, #{%w[truly really surely][index]}.")).to include('outcome' => 'done')
        finishes(one)
        travel 21.seconds
        publish_waiting
      end
      expect(published.size).to eq(3)
    end

    it 'pause public AI replies after the third: the next one is refused, and a reply that waited stays' do
      waiting = comes('And the shade?', of: another_thread)
      expect(proposes(:reply, comment: waiting, text: 'It costs 12 pounds.')).to include('outcome' => 'done')
      finishes(waiting)

      check_after 16.minutes

      expect((1..3).map { |number| own(number).state }).to all(eq('hidden'))
      expect(stops.sole).to have_attributes(kind: 'platform_suppressed', comment_account: store)
      expect(section(:get, 'agent')['stops']).to contain_exactly(include('kind' => 'platform_suppressed', 'liftable' => true, 'comment_account' => include('platform' => 'tiktok')))
      publish_waiting
      expect(published.size).to eq(3)
      expect(waiting.proposals.sole).to have_attributes(state: 'withdrawn', reason: 'paused')
      expect(waiting.thread.conversation.reload).to be_open

      next_one = received('7310000000000000031', 'Is it in stock?')
      expect(next_one.thread.conversation).to be_pending
      expect(proposes(:reply, comment: next_one, text: 'Yes, it is in stock.')).to eq('outcome' => 'refused', 'reason' => 'paused')
      expect(finishes(next_one)).to eq('open')
    end

    it 'count no more once TikTok shows them' do
      deliver_tiktok('set_to_public', comment_id: reply_id(3), at: Time.current)
      check_after 16.minutes
      expect(proposals.where.not(suppressed_at: nil).count).to eq(2)
      expect(stops).to be_empty

      deliver_tiktok('set_to_public', comment_id: reply_id(1), at: Time.current)
      expect(proposals.where.not(suppressed_at: nil).sole.comment_action.external_id).to eq(reply_id(2))
      expect(own(1).reload).not_to be_hidden
    end
  end

  it "leaves a person's own reply that TikTok does not show out of the agent's count" do
    conversation.open!
    SendReplyJob.perform_now(written('It is 49 pounds').id)
    check_after 16.minutes

    expect(own).to be_hidden
    expect(proposals).to be_empty
    expect(stops).to be_empty
  end

  it 'loses the texts of the comment, the draft and the note when TikTok says that its author deleted it' do
    proposes(:reply)
    note = create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, private: true, sender: bot, content: 'Asks about the lamp')
    expect(finishes).to eq('open')

    deliver_tiktok('delete', at: Time.current)

    expect(comment.reload).to have_attributes(state: 'deleted_by_author', text: nil)
    expect(comment.message.content).to eq('Comment deleted')
    expect(note.reload.content).to eq('Comment deleted')
    expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'comment_deleted', proposed_text: nil)
    expect(conversation.reload).to be_resolved
  end

  it 'does not publish a reply that waited when TikTok says that the comment is gone' do
    answered_automatically
    proposes(:reply)
    finishes
    deliver_tiktok('delete', at: Time.current)
    publish_waiting

    expect(published).to be_empty
    expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'comment_deleted')
  end

  it 'gives the reply back to the team when the TikTok account was disconnected before its moment' do
    answered_automatically
    proposes(:reply)
    finishes
    store.authorization.end!('disconnected')
    publish_waiting

    expect(published).to be_empty
    expect(proposals.last).to have_attributes(state: 'failed', reason: 'tiktok_not_connected')
    expect(conversation.reload).to be_open
  end

  describe 'where to buy' do
    def says(record = store, user: administrator, **params)
      section(:patch, "accounts/#{record.id}", user: user, **params)
    end

    it 'is chosen by an administrator, with or without the switch, and taken back' do
      expect(section(:get, 'accounts')['accounts'].sole).to include('where_to_buy' => nil)
      expect(agent_calls(:get)['where_to_buy']).to be_nil

      expect(says(where_to_buy: 'shop')).to include('where_to_buy' => 'shop', 'enabled' => true)
      expect(agent_calls(:get)['where_to_buy']).to eq('shop')
      expect(says(where_to_buy: 'basket', enabled: false)).to include('where_to_buy' => 'basket', 'enabled' => false)
      expect(says(enabled: true)).to include('where_to_buy' => 'basket', 'enabled' => true)
      expect(says(where_to_buy: nil)).to include('where_to_buy' => nil)
    end

    it 'is none of our making, not for a Page, and not for a member to change' do
      page = create(:inclamo_comment_account, :with_inbox, account: account)

      expect(says(where_to_buy: 'https://shop.example.com')['error']).to eq('where_to_buy_unknown')
      expect(says(page, where_to_buy: 'shop')['error']).to eq('where_to_buy_unknown')
      expect(says(where_to_buy: 'shop', enabled: 'maybe')['error']).to eq('switch_missing')
      expect(says(user: agent, where_to_buy: 'shop')['error']).to eq('forbidden')
      expect([store, page].map { |record| record.reload.where_to_buy }).to eq([nil, nil])
    end
  end
end
