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
    fourth = create(:inclamo_comment, thread: thread, external_id: '7310000000000000004', parent_external_id: third.external_id, written_at: 1.minute.ago)

    expect([comment, second, third, fourth].map { |one| rules.reply_target(one) }).to all(eq(comment.external_id))
  end

  it 'climbs no circle of parents for ever' do
    create(:inclamo_comment, thread: thread, external_id: '7310000000000000002', parent_external_id: '7310000000000000003')
    circle = create(:inclamo_comment, thread: thread, external_id: '7310000000000000003', parent_external_id: '7310000000000000002')

    expect(rules.reply_target(circle)).to be_present
  end

  it 'answers a reply whose first-level comment the helpdesk does not hold' do
    stub_reply
    create(:inclamo_comment, thread: thread, external_id: '7310000000000000002', parent_external_id: '7310000000000000099', written_at: 1.minute.ago)

    expect(answer('It is 49 pounds').status).to eq('sent')
    expect(tiktok_json(published.sole)).to include('comment_id' => '7310000000000000099', 'video_id' => TiktokCommentsStubs::VIDEO_ID)
  end

  # Another person's comment, two replies to it, and the commenter's question in
  # answer to the second one.
  describe 'an answer deep in a thread whose confirmation was lost' do
    let(:of_another) { create(:inclamo_comment_thread, commented_post: commented_post, commenter_id: 'another-commenter') }
    let(:first_level) { create(:inclamo_comment, thread: of_another, external_id: '7310000000000000011') }
    let(:reply) { tiktok_comment(id: reply_id, owner: true, text: 'It is 49 pounds', at: Time.current, parent_comment_id: first_level.external_id) }
    let!(:publishing) do
      stub_request(:post, %r{/business/comment/reply/create/}).to_timeout.then.to_return(tiktok_answer({ comment_id: '7310000000000000009' }))
    end
    let!(:message) do
      second = create(:inclamo_comment, thread: of_another, external_id: '7310000000000000012', parent_external_id: first_level.external_id)
      third = create(:inclamo_comment, thread: of_another, external_id: '7310000000000000013', parent_external_id: second.external_id)
      create(:inclamo_comment, thread: thread, external_id: '7310000000000000014', parent_external_id: third.external_id, written_at: 1.minute.ago,
                               message: said('And the black one?'))
      answer('It is 49 pounds')
    end

    it 'is looked for once more before it is published, and published only when it is not there then' do
      stub_tiktok(:get, 'business/comment/reply/list', tiktok_list(:comments))

      expect { try_again }.to have_enqueued_job(SendReplyJob).with(message.id).at(be_within(10.seconds).of(2.minutes.from_now))
      expect(message.external_error).to eq(I18n.t('inclamo.comments.replies.send_errors.outcome_open'))
      expect(publishing).to have_been_requested.once

      travel 121.seconds
      expect(try_again).to have_attributes(status: 'sent', source_id: '7310000000000000009')
      expect(publishing).to have_been_requested.twice
    end

    # Which code TikTok answers then, its pages do not say.
    it 'is settled when the comments it stood under are gone' do
      Inclamo::Comment.where(post: commented_post).find_each(&:deleted_by_author!)
      stub_tiktok(:get, 'business/comment/reply/list', {}, code: 40_002)
      travel 3.minutes

      expect(try_again).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.comments.errors.comment_deleted'))
      expect(Inclamo::CommentAction.sole).to be_refused
      expect(publishing).to have_been_requested.once
    end

    def try_again
      Messages::StatusUpdateService.new(message, 'sent').perform
      SendReplyJob.perform_now(message.id)
      message.reload
    end

    it 'is found where TikTok put it, and not published again' do
      expect(message.status).to eq('failed')
      stub_tiktok(:get, 'business/comment/reply/list', tiktok_list(:comments, reply), seen: published)

      expect(try_again).to have_attributes(status: 'sent', source_id: reply_id)

      expect(tiktok_query(published.sole)['comment_id']).to eq(first_level.external_id)
      expect(publishing).to have_been_requested.once
    end

    it "is settled by a reading that comes first, and stays out of the other person's conversation" do
      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video))
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(id: first_level.external_id, replies: 1, reply_list: [reply])))
      travel 2.minutes

      read_tiktok(store)

      expect(own).to have_attributes(own: true, message: message)
      expect(message.reload).to have_attributes(status: 'sent', source_id: reply_id)
      expect(of_another.conversation.messages.outgoing).to be_empty
      expect(try_again.status).to eq('sent')
      expect(publishing).to have_been_requested.once
    end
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

  it 'refuses a reply under a hidden first-level comment, however deep it would stand' do
    second = create(:inclamo_comment, thread: thread, external_id: '7310000000000000002', parent_external_id: comment.external_id, written_at: 2.minutes.ago)
    third = create(:inclamo_comment, thread: thread, external_id: '7310000000000000003', parent_external_id: second.external_id, written_at: 1.minute.ago)
    comment.hidden!

    expect([second, third].map { |one| rules.refusal(:public_reply, Inclamo::Comment.find(one.id)) }).to all(eq(:first_comment_hidden))
    expect(answer('Hello')).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.comments.errors.first_comment_hidden'))
    expect(published).to be_empty
  end

  it "publishes an answer to the store's own reply under the comment that reply answers, also past another reply of the store" do
    later = create(:inclamo_comment, thread: thread, external_id: '7310000000000000005', written_at: 1.minute.ago, message: said('And the shade?'))
    first, second = %w[7310000000000000021 7310000000000000022].map do |id|
      parent = id.end_with?('1') ? comment.external_id : '7310000000000000021'
      create(:inclamo_comment, post: commented_post, thread: thread, own: true, external_id: id, parent_external_id: parent, message: said('From the app'))
    end
    comment.update!(reply_external_id: first.external_id)
    stub_reply

    message = create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, content: 'It is 49 pounds', sender: agent,
                               content_attributes: { in_reply_to: second.message_id })
    SendReplyJob.perform_now(message.id)

    expect(tiktok_json(published.sole)['comment_id']).to eq(comment.external_id)
    expect(later.reload.reply_external_id).to be_nil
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
      expect(Inclamo::TiktokCommentState.suppressed.count).to eq(1)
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
      expect(Inclamo::TiktokCommentState.suppressed.count).to eq(0)
    end

    it 'loses the mark when a reading finds it public' do
      check_after 20.minutes
      reply = tiktok_comment(id: reply_id, owner: true, parent_comment_id: comment.external_id)
      stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, tiktok_comment(replies: 1, reply_list: [reply])))
      travel 1.minute
      read_tiktok(store)

      check_after 5.minutes

      expect(own.reload).not_to be_hidden
      expect(Inclamo::TiktokCommentState.suppressed.count).to eq(0)
      expect(conversation.messages.activity.count).to eq(2)
    end

    it 'is not marked after a reading that showed it public, although its event was lost, unless a later one finds it hidden' do
      reply = tiktok_comment(id: reply_id, owner: true, parent_comment_id: comment.external_id)
      stub_tiktok(:get, 'business/comment/list') { tiktok_list(:comments, tiktok_comment(replies: 1, reply_list: [reply])) }
      travel 5.minutes
      read_tiktok(store)

      check_after 11.minutes
      expect(lines).to be_empty
      expect(own.reload).not_to be_hidden

      reply = reply.merge(status: 'HIDDEN')
      travel 1.minute
      read_tiktok(store)
      check_after 1.minute
      expect(conversation.messages.activity.pluck(:content)).to eq([I18n.t('inclamo.comments.tiktok.reply_suppressed', text: 'It is 49 pounds')])
      expect(own.reload).to be_hidden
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
      expect(Inclamo::TiktokCommentState.suppressed.count).to eq(0)
    end
  end
end
