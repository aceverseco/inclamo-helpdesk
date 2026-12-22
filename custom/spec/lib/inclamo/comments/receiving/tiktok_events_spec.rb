# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The comment events of a TikTok account, as its webhook brings them
# (docs/behavior/social-comments/spec.md). TikTok has no edits; who sees a
# comment changes instead.
RSpec.describe Inclamo::Comments::Receiving::Tiktok do
  include TiktokCommentsStubs
  include ActiveJob::TestHelper

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let!(:comment_account) { connect_tiktok(account) }
  let(:id) { '7310000000000000001' }
  let(:asked) { [] }
  # What business/comment/list has, by id.
  let(:listed) { { id => tiktok_comment(id: id) } }

  before do
    stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video))
    stub_tiktok(:get, 'business/comment/list', seen: asked) do |request|
      tiktok_list(:comments, *JSON.parse(tiktok_query(request)['comment_ids']).filter_map { |one| listed[one] })
    end
  end

  def comment(external_id = id)
    Inclamo::Comment.known('tiktok', external_id)
  end

  it "opens the commenter's conversation under the video with the name a second call gives, once for a repeated event" do
    2.times { expect(deliver_tiktok('insert')).to be_empty }

    conversation = comment.thread.conversation
    expect(conversation).to have_attributes(inbox_id: comment_account.inbox_id, custom_attributes: { 'inclamo_channel' => 'tiktok_comment' })
    expect(conversation.contact.name).to eq('Jamie Example')
    expect(conversation.messages.sole).to have_attributes(message_type: 'incoming', content: 'How much is the lamp?')
    expect(comment).to have_attributes(own: false, author_id: TiktokCommentsStubs::COMMENTER_ID)
    expect(comment.post).to have_attributes(external_id: TiktokCommentsStubs::VIDEO_ID, caption: 'Our new lamp', media_type: 'VIDEO', ad: false)
    expect(asked.size).to eq(1)
  end

  it 'calls a commenter TikTok gives no name by the platform' do
    listed[id] = tiktok_comment(display_name: '', username: '')
    deliver_tiktok('insert')

    expect(comment.thread.conversation.contact.name).to eq('TikTok commenter')
  end

  it "never takes the account's own comment for a commenter's" do
    listed[id] = tiktok_comment(owner: true)
    listed['7310000000000000002'] = tiktok_comment(id: '7310000000000000002', owner: true, parent_comment_id: '7310000000000000003', text: 'It is 49 pounds')
    listed['7310000000000000003'] = tiktok_comment(id: '7310000000000000003')

    expect(deliver_tiktok('insert')).to be_empty
    expect(comment).to have_attributes(own: true, thread: nil)

    # A reply the store wrote in TikTok's app is the team's in the conversation.
    expect(deliver_tiktok('insert', comment_id: '7310000000000000002', parent: '7310000000000000003')).to be_empty
    messages = comment('7310000000000000003').thread.conversation.messages.order(:id)
    expect(messages.map { |message| message.slice(:message_type, :content) }).to eq(
      [{ 'message_type' => 'incoming', 'content' => 'How much is the lamp?' }, { 'message_type' => 'outgoing', 'content' => 'It is 49 pounds' }]
    )
  end

  it 'tries again when the list does not have the comment yet, and leaves one deleted meanwhile' do
    listed.clear
    expect(deliver_tiktok('insert').size).to eq(1)

    deliver_tiktok('delete', at: 10.seconds.ago)
    expect(deliver_tiktok('insert')).to be_empty
    expect(comment).to be_nil
  end

  it 'follows a comment that is hidden, seen by friends only, public again and deleted' do
    deliver_tiktok('insert', at: 5.minutes.ago)

    { 'set_to_hidden' => 'hidden', 'set_to_public' => 'visible', 'set_to_friends_only' => 'hidden', 'delete' => 'deleted' }.each_with_index do |(action, state), step|
      deliver_tiktok(action, at: (4 - step).minutes.ago)
      expect(comment.reload.state).to start_with(state), "#{action}: #{comment.state}"
    end
  end

  it 'leaves the state of the latest event when an older one comes after it' do
    deliver_tiktok('insert', at: 5.minutes.ago)
    deliver_tiktok('set_to_public', at: 1.minute.ago)

    deliver_tiktok('set_to_hidden', at: 2.minutes.ago)

    expect(comment.reload).not_to be_hidden
  end

  it 'takes a comment another event names first, in the state it has' do
    listed[id] = tiktok_comment(status: 'HIDDEN')

    expect(deliver_tiktok('set_to_hidden')).to be_empty

    expect(comment).to be_hidden
  end

  it 'leaves an event of an account nobody connected or of a kind nobody knows' do
    expect(deliver_tiktok('insert', open_id: '-000Unknown')).to be_empty
    expect(deliver_tiktok('pinned')).to be_empty
    expect(deliver_tiktok('insert', video_id: nil)).to be_empty
    expect(Inclamo::Comment.count).to eq(0)
  end

  it 'reads nothing while the account is stopped, and counts what it dropped' do
    comment_account.authorization.end!('authorization_revoked')

    expect(deliver_tiktok('insert')).to be_empty

    expect(asked).to be_empty
    expect(comment_account.reload.dropped_events).to eq(1)
  end
end
