# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# What a person does with a comment under a TikTok video, and what becomes of a
# reply TikTok took (docs/behavior/social-comments/spec.md).
RSpec.describe 'Answering and moderating on TikTok' do # rubocop:disable RSpec/DescribeClass
  include TiktokCommentsStubs
  include ActiveJob::TestHelper

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let(:store) { connect_tiktok(account) }
  let(:agent) { create(:user, account: account, role: :agent).tap { |user| create(:inbox_member, inbox: store.inbox, user: user) } }
  let(:commented_post) { create(:inclamo_comment_post, comment_account: store, external_id: TiktokCommentsStubs::VIDEO_ID) }
  let(:thread) { create(:inclamo_comment_thread, commented_post: commented_post, commenter_id: TiktokCommentsStubs::COMMENTER_ID) }
  let(:conversation) { thread.conversation }
  let!(:comment) { create(:inclamo_comment, thread: thread, external_id: '7310000000000000001', message: said('How much is the lamp?')) }
  let(:reply_id) { '7310000000000000008' }
  let(:published) { [] }
  let(:replies) { Inclamo::Comments::Tiktok::SuppressedReplies }
  let(:own) { Inclamo::Comment.known('tiktok', reply_id) }
  let(:lines) { conversation.messages.activity.order(:id).pluck(:content) }

  after { travel_back }

  def said(text)
    create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :incoming, sender: conversation.contact, content: text)
  end

  def answer(text)
    message = create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, content: text, sender: agent)
    SendReplyJob.perform_now(message.id)
    message.reload
  end

  def stub_reply
    stub_tiktok(:post, 'business/comment/reply/create', { comment_id: reply_id }, seen: published)
  end

  def rules
    Inclamo::Comments::Platform.for('tiktok')
  end

  it 'publishes a reply under the comment, and offers no private message' do
    stub_reply

    expect(answer('It is 49 pounds')).to have_attributes(status: 'sent', source_id: reply_id)

    expect(tiktok_json(published.sole)).to include('comment_id' => comment.external_id, 'text' => 'It is 49 pounds')
    expect(own).to have_attributes(own: true, parent_external_id: comment.external_id)
    expect(Inclamo::Comments::Presenter.comment(comment.reload)[:actions]).to eq(%i[public_reply hide like])
    expect(Inclamo::Comments::Presenter.comment(comment)[:refusals]).to match(show: anything, unlike: anything, delete: include(code: :tiktok_delete_own_only))
  end

  it 'answers a reply under the comment that stands above it, since TikTok has two levels' do
    second = create(:inclamo_comment, thread: thread, external_id: '7310000000000000002', parent_external_id: comment.external_id, written_at: 1.minute.ago)
    third = create(:inclamo_comment, thread: thread, external_id: '7310000000000000003', parent_external_id: second.external_id, written_at: 1.minute.ago)

    expect([comment, second, third].map { |one| rules.reply_target(one) }).to all(eq(comment.external_id))
  end

  it 'publishes 1,200 characters and refuses more before TikTok is asked' do
    stub_reply
    expect(answer('a' * 1200).status).to eq('sent')

    expect(answer('a' * 1201)).to have_attributes(status: 'failed', external_error: include('1,200'))
    # An emoji may count as two.
    expect(answer("#{'a' * 1199}😀").status).to eq('failed')
    expect(published.size).to eq(1)
  end

  it 'refuses a reply to a hidden comment, the deletion of a commenter\'s, and everything once the account is disconnected' do
    comment.hidden!
    expect(answer('Hello')).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.comments.errors.tiktok_comment_hidden'))
    expect(rules.refusal(:delete, comment)).to eq(:tiktok_delete_own_only)
    expect(rules.refusal(:show, comment)).to be_nil

    comment.visible!
    store.authorization.end!('disconnected')
    expect(answer('Hello')).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.comments.errors.tiktok_not_connected'))
    expect(published).to be_empty
  end

  it 'says when a new sign-in is needed' do
    stub_tiktok(:post, 'business/comment/reply/create', {}, code: 40_105)
    stub_tiktok(:post, 'tt_user/oauth2/refresh_token', {}, code: 40_107)

    expect(answer('Hello')).to have_attributes(status: 'failed', external_error: start_with(I18n.t('inclamo.comments.errors.tiktok_sign_in')))
    expect(store.reload.stopped_reason).to eq('authorization_revoked')
  end

  describe 'a reply no event makes public' do
    before do
      stub_reply
      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video))
      answer('It is 49 pounds')
    end

    def check_after(time)
      travel time
      Inclamo::Comments::Tiktok::SuppressedRepliesJob.perform_now
    end

    it 'counts as suppressed after 15 minutes and is shown as such, once' do
      check_after 14.minutes
      expect(own.reload).not_to be_hidden

      2.times { check_after 2.minutes }

      expect(own.reload).to be_hidden
      expect(lines).to eq([I18n.t('inclamo.comments.tiktok.reply_suppressed', text: 'It is 49 pounds')])
      expect(replies.among_last(store, 50)).to eq(1)
    end

    it 'is public with the event that says so' do
      deliver_tiktok('set_to_public', comment_id: reply_id, parent: comment.external_id)
      check_after 20.minutes

      expect(own.reload).not_to be_hidden
      expect(lines).to be_empty
    end

    it 'loses the mark when the event comes late' do
      check_after 20.minutes
      deliver_tiktok('set_to_public', comment_id: reply_id, parent: comment.external_id)
      expect(own.reload).not_to be_hidden
      expect(lines.last).to eq(I18n.t('inclamo.comments.tiktok.reply_shown', text: 'It is 49 pounds'))
      expect(replies.among_last(store, 50)).to eq(0)
    end

    it 'loses the mark when a reading finds it public' do
      check_after 20.minutes
      reply = tiktok_comment(id: reply_id, owner: true, parent_comment_id: comment.external_id)
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(replies: 1, reply_list: [reply])))
      travel 1.minute
      Inclamo::Comments::Receiving::Poll.new(store.reload).call

      check_after 5.minutes

      expect(own.reload).not_to be_hidden
      expect(replies.among_last(store, 50)).to eq(0)
      expect(conversation.messages.activity.count).to eq(2)
    end

    it "means nothing where TikTok's events do not come to this installation, or came only later" do
      store.authorization.update!(webhook_since: nil)
      check_after 20.minutes
      store.authorization.update!(webhook_since: 1.minute.ago)
      check_after 5.minutes

      expect(own.reload).not_to be_hidden
    end

    it 'means nothing for a reply that was deleted' do
      deliver_tiktok('delete', comment_id: reply_id, parent: comment.external_id)
      check_after 20.minutes

      expect(own.reload).to be_deleted_on_platform
      expect(replies.among_last(store, 50)).to eq(0)
    end
  end
end
