# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/connected_comments')

# The public reply, from the message a person writes to the comment under the
# post, through Chatwoot's send job (capability social-comments).
RSpec.describe Inclamo::Comments::ReplyService do
  include ActiveJob::TestHelper

  include_context 'with a comment on a connected Page'

  let(:replies_path) { "#{comment.external_id}/comments" }
  let(:published) { [] }
  let(:action) { Inclamo::CommentAction.order(:id).find_by(kind: 'public_reply') }

  before { comment }

  def stub_reply(path = replies_path, id: '18000000000000900', seen: published)
    stub_graph(:post, path, { id: id }, seen: seen)
  end

  # Facebook lists what stands under a comment as comments, Instagram as replies.
  def stub_listed(path, *replies, **)
    stub_graph(:get, path, { data: replies }, **)
  end

  # Chatwoot's Retry of a failed message.
  def retried(message)
    post_retry(message)
    answer(message)
  end

  def post_retry(message)
    Messages::StatusUpdateService.new(message, 'sent').perform
  end

  describe 'a reply of a person' do
    it "is published under the commenter's last comment, and names the platform's comment" do
      create(:inclamo_comment, thread: thread, external_id: '17000000000000001', written_at: 3.hours.ago)
      stub_reply

      message = answer(written)

      expect(published.map { |request| graph_form(request) }).to eq([{ 'message' => 'It is 49 pounds' }])
      expect(message).to have_attributes(status: 'sent', source_id: '18000000000000900', external_error: nil)
      expect(message.content_attributes).to include('inclamo_comment_id' => comment.id, 'inclamo_comment_action_id' => action.id)
      expect(action).to have_attributes(outcome: 'done', user: agent, comment: comment, external_id: '18000000000000900', content: 'It is 49 pounds')
      expect(comment.reload.reply_external_id).to eq('18000000000000900')
    end

    it "is kept as a comment of the store's own, which the event about it does not write again" do
      stub_reply
      message = answer(written)

      own = Inclamo::Comment.known('facebook', '18000000000000900')
      expect(own).to have_attributes(own: true, message: message, thread: thread, parent_external_id: comment.external_id, text: 'It is 49 pounds',
                                     author_id: store.external_id)

      # The event may also come first.
      create(:inclamo_comment, :own, thread: thread, external_id: '18000000000000901')
      stub_reply(id: '18000000000000901')
      second = answer(written('In black too'))
      expect(Inclamo::Comment.known('facebook', '18000000000000901').message).to eq(second)
    end

    it 'answers the comment chosen in the thread' do
      chosen = create(:inclamo_comment, thread: thread, external_id: '17000000000000001', written_at: 3.hours.ago, message: said('Is it new?'))
      stub_reply('17000000000000001/comments')

      answer(written('Yes', content_attributes: { in_reply_to: chosen.message_id }))

      expect(published.size).to eq(1)
      expect(action.comment).to eq(chosen)
    end

    it 'answers the last comment of the moment it was written, and names it, whatever comes before it is sent' do
      message = written
      create(:inclamo_comment, thread: thread, external_id: '18000000000000002', written_at: 1.minute.ago, message: said('Is it broken again?'))
      stub_reply

      answer(message)

      expect(published.size).to eq(1)
      expect(message).to have_attributes(in_reply_to: comment.message_id, status: 'sent')
      expect(written('Between us', private: true).in_reply_to).to be_nil
    end

    it "goes under the comment that the store's chosen reply answers, sent here or written in the platform's app" do
      stub_reply
      reply = answer(written)
      from_app = create(:inclamo_comment, :own, thread: thread, external_id: '18000000000000300', parent_external_id: comment.external_id,
                                                message: written('Or 80 for two', sender: nil, source_id: '18000000000000300'))
      create(:inclamo_comment, thread: thread, external_id: '18000000000000002', written_at: 1.minute.ago, message: said('Is it broken again?'))

      [reply.id, from_app.message_id].each_with_index do |chosen, number|
        stub_reply(id: "1800000000000095#{number}")
        answer(written("And 45 for two, #{number}", content_attributes: { in_reply_to: chosen }))
      end

      expect(published.size).to eq(3)
      expect(Inclamo::CommentAction.pluck(:comment_id).uniq).to eq([comment.id])
    end

    it 'is refused when what it replies to is no comment' do
      note = written('Between us', private: true)

      expect(answer(written('Yes', content_attributes: { in_reply_to: note.id })))
        .to have_attributes(status: 'failed', external_error: a_string_starting_with('What this message replies to is no comment'))
      expect(Inclamo::CommentAction.count).to eq(0)
    end

    it 'leaves as plain text, a link as its address' do
      stub_reply

      answer(written("**It is** 49 _pounds_ & in stock: [the lamp](https://example.com/lamp?a_b_c=1) <https://example.com/x>\n\n- black\n- ~~white~~"))

      expect(graph_form(published.first)['message'])
        .to eq("It is 49 pounds & in stock: the lamp https://example.com/lamp?a_b_c=1 https://example.com/x\n\n- black\n- white")
    end

    it 'is published when a person sends it with a macro' do
      stub_reply
      macro = create(:macro, account: account, created_by: agent, updated_by: agent, actions: [{ action_name: 'send_message', action_params: ['It is 49 pounds'] }])

      Macros::ExecutionService.new(macro, conversation, agent).perform
      message = answer(conversation.messages.outgoing.last)

      expect(published.size).to eq(1)
      expect(message).to have_attributes(status: 'sent', source_id: '18000000000000900')
    end

    it 'is not published once more when the job runs again, or after a wrong status and Retry' do
      stub_reply
      message = answer(written)

      answer(message)
      Messages::StatusUpdateService.new(message, 'failed', 'Set by hand').perform
      expect(retried(message)).to have_attributes(status: 'sent', source_id: '18000000000000900')
      expect(published.size).to eq(1)
    end
  end

  describe 'on Instagram' do
    let(:platform) { 'instagram' }

    it 'stands under the first-level comment of the reply it answers' do
      nested = create(:inclamo_comment, thread: thread, external_id: '18000000000000002', parent_external_id: comment.external_id, written_at: 1.minute.ago)
      stub_reply("#{comment.external_id}/replies")

      answer(written)

      # As in Instagram's app: under that comment nobody could tell whom it answers.
      expect(graph_form(published.sole)['message']).to eq('@Jamie Example It is 49 pounds')
      expect(action).to have_attributes(comment: nested, content: '@Jamie Example It is 49 pounds')
      expect(Inclamo::Comment.known('instagram', '18000000000000900').parent_external_id).to eq(comment.external_id)
    end

    it 'does not name the person twice' do
      create(:inclamo_comment, thread: thread, external_id: '18000000000000002', parent_external_id: comment.external_id, written_at: 1.minute.ago,
                               author_name: 'jamie.example')
      stub_reply("#{comment.external_id}/replies")

      answer(written('@Jamie.Example it is 49 pounds'))

      expect(graph_form(published.sole)['message']).to eq('@Jamie.Example it is 49 pounds')
    end

    it 'is refused under a comment that stands under a hidden one' do
      comment.update!(state: 'hidden')
      nested = create(:inclamo_comment, thread: thread, external_id: '18000000000000002', parent_external_id: comment.external_id, written_at: 1.minute.ago)

      expect(nested.platform_rules.refusal(:public_reply, nested)).to eq(:first_comment_hidden)
      expect(answer(written).external_error).to start_with('This comment stands under a hidden one')
    end

    it 'is refused under a hidden comment, before the platform is called' do
      comment.update!(state: 'hidden')

      expect(answer(written)).to have_attributes(status: 'failed', external_error: a_string_starting_with('Instagram takes no reply to a hidden comment'))
      expect(Inclamo::CommentAction.count).to eq(0)
    end
  end

  # Nothing is stubbed: a call to the platform would fail the example.
  describe 'what is not published' do
    before { conversation.update!(status: :open) }

    def expect_not_published(message)
      expect(message).to have_attributes(status: 'failed', source_id: nil,
                                         external_error: a_string_starting_with('Not published. Only what a team member writes'))
      expect(Inclamo::CommentAction.count).to eq(0)
    end

    it 'is an auto-resolve text, a greeting, an out-of-office text and a survey, on Retry too' do
      account.update!(auto_resolve_message: 'We close this for now')
      conversation.inbox.update!(greeting_enabled: true, greeting_message: 'Hello from the store', out_of_office_message: 'We are away')
      templates = [MessageTemplates::Template::AutoResolve, MessageTemplates::Template::Greeting, MessageTemplates::Template::OutOfOffice,
                   MessageTemplates::Template::CsatSurvey]

      templates.each { |template| template.new(conversation: Conversation.find(conversation.id)).perform }
      automatic = conversation.messages.template.to_a

      expect(automatic.size).to eq(4)
      automatic.each { |message| expect_not_published(answer(message)) }
      expect_not_published(retried(automatic.first))
    end

    it "is an automation rule's message" do
      rule = create(:automation_rule, account: account, actions: [{ action_name: 'send_message', action_params: ['Thank you for the comment'] }])

      AutomationRules::ActionService.new(rule, account, conversation).perform

      expect_not_published(answer(conversation.messages.outgoing.last))
    end

    it "is a bot's message, and a person's text that a rule sends" do
      expect_not_published(answer(written('Hello', sender: create(:agent_bot, account: account))))
      expect_not_published(answer(written('Hello', content_attributes: { automation_rule_id: 1 })))
    end

    it 'is a private note, which is not marked either' do
      expect(answer(written(private: true))).to have_attributes(status: 'sent', source_id: nil)
    end

    it 'is a reply with an attachment' do
      message = written
      message.attachments.create!(account_id: account.id, file_type: :image,
                                  file: { io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png' })

      expect(answer(message)).to have_attributes(status: 'failed', external_error: a_string_including('A public reply holds text only'))
      expect(Inclamo::CommentAction.count).to eq(0)
    end

    it 'is a reply when no comment is left, when the comment is deleted, and when comments are off' do
      chosen = { content_attributes: { in_reply_to: comment.message_id } }
      late = written
      comment.update!(state: 'deleted_by_author')
      expect(answer(late).external_error).to eq('This comment is deleted on the platform.')
      expect(answer(written).external_error).to start_with('There is no comment left to answer')
      expect(answer(written(**chosen)).external_error).to eq('This comment is deleted on the platform.')

      comment.update!(state: 'visible')
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { expect(answer(written).external_error).to start_with('Comments of this account are turned off') }
      store.update!(enabled: false)
      expect(answer(written).external_error).to start_with('Comments of this account are turned off')
      page_inbox.destroy!
      expect(answer(written).external_error).to start_with('The Page of this account is no longer connected')
    end

    it 'is a message deleted before its turn came' do
      message = written
      message.update!(content: 'This message was deleted', content_attributes: { deleted: true })

      expect(answer(message)).to have_attributes(status: 'sent', source_id: nil)
    end

    it "is the store's own comment from the platform's app, shown as the team's" do
      own = create(:inclamo_comment, :own, thread: thread)
      message = written('Thank you!', sender: nil, **Inclamo::Comments::Mapping.comment_message_attributes(own))

      expect(answer(message)).to have_attributes(status: 'sent', source_id: own.external_id)
    end
  end

  describe 'a refused reply' do
    it "is marked as failed with the platform's reason, and Retry sends it again" do
      stub_graph(:post, replies_path, graph_error(200, message: 'Comments are closed for specs'), status: 403)
      allow(Rails.logger).to receive(:warn)
      message = answer(written)

      expect(message).to have_attributes(status: 'failed', source_id: nil)
      expect(message.external_error).to include('did not grant the permission', "The platform's reason: Comments are closed for specs")
      expect(action).to have_attributes(outcome: 'refused', error_code: '200')
      expect(Rails.logger).to have_received(:warn).with(a_string_matching(/public_reply #{action.id} refused: .*PermissionMissing code=200/))
      expect(Rails.logger).not_to have_received(:warn).with(a_string_matching(/49 pounds|#{MetaCommentsStubs::PAGE_TOKEN}|Jamie/))

      stub_reply
      expect(retried(message)).to have_attributes(status: 'sent', source_id: '18000000000000900', external_error: nil)
      expect([published.size, Inclamo::CommentAction.count]).to eq([1, 1])
    end

    it "is said in the account's language" do
      account.update!(locale: 'uk')
      stub_graph(:post, replies_path, graph_error(1, message: 'x').deep_merge(error: { code: 100 }), status: 400)

      expect(answer(written).external_error).to eq('Платформа відхилила цю відповідь, тож нічого не опубліковано. Причина платформи: x')
    end
  end

  describe 'a reply whose answer was lost' do
    let(:message) { written }

    before do
      stub_graph_silence(:post, replies_path)
      answer(message)
    end

    def on_platform(**more)
      facebook_comment(id: '18000000000000900', text: "It is  49 pounds\n", from: { id: store.external_id, name: 'Example Store' },
                       created_time: Time.current.iso8601, **more)
    end

    it 'is unknown, and says so' do
      expect(message).to have_attributes(status: 'failed', source_id: nil, external_error: a_string_starting_with('The platform did not answer'))
      expect(action.outcome).to eq('unknown')
    end

    it 'is found under the post on Retry, and not published again' do
      stub_reply
      stub_listed(replies_path, facebook_comment(id: '18000000000000800', text: 'Me too'), on_platform)

      expect(retried(message)).to have_attributes(status: 'sent', source_id: '18000000000000900')
      expect(published).to be_empty
      expect(action.reload).to have_attributes(outcome: 'done', external_id: '18000000000000900')
    end

    it 'is not published again while the platform may still be publishing it: it is looked for once more after that' do
      stub_reply(id: '18000000000000950')
      stub_listed(replies_path)

      post_retry(message)
      expect { answer(message) }.to have_enqueued_job(SendReplyJob).with(message.id).at(be_within(10.seconds).of(2.minutes.from_now))
      expect(message).to have_attributes(status: 'failed', external_error: a_string_including('looks again in two minutes by itself'))
      expect(action.reload.outcome).to eq('unknown')
      expect(published).to be_empty

      travel(121.seconds)
      stub_listed(replies_path, on_platform)
      expect(answer(message)).to have_attributes(status: 'sent', source_id: '18000000000000900', external_error: nil)
      expect(published).to be_empty
    end

    it 'is published on Retry when it is not there after a while' do
      travel(3.minutes)
      stub_reply(id: '18000000000000950')
      stub_listed(replies_path)

      expect(retried(message)).to have_attributes(status: 'sent', source_id: '18000000000000950')
      expect(published.size).to eq(1)
    end

    it "is not taken for the same words of a commenter, or for the store's own from before" do
      travel(3.minutes)
      stub_reply(id: '18000000000000950')
      stub_listed(replies_path, on_platform(from: { id: commenter_id, name: 'Jamie Example' }), on_platform(created_time: 1.day.ago.iso8601))

      expect(retried(message).source_id).to eq('18000000000000950')
      expect(published.size).to eq(1)
    end

    it 'stays unknown while the platform cannot be asked or does not show everything' do
      stub_reply
      stub_graph(:get, replies_path, graph_error(4), status: 400)
      expect(retried(message)).to have_attributes(status: 'failed', external_error: a_string_starting_with('The platform did not answer'))
      expect(action.reload.outcome).to eq('unknown')

      stub_graph(:get, replies_path, { data: [], paging: { cursors: { after: 'more' }, next: 'https://graph.facebook.com/next' } })
      expect(retried(message).status).to eq('failed')
      expect(action.reload.outcome).to eq('unknown')
      expect(published).to be_empty
    end

    it 'is not published any more when it is not there and the comment is gone' do
      travel(3.minutes)
      stub_reply
      # What Meta answers about the replies of a comment that is gone, and of one it may not show.
      stub_graph(:get, replies_path, graph_error(100, subcode: 33), status: 400)
      expect(retried(message).external_error).to start_with('The platform did not answer')

      travel(3.minutes)
      comment.update!(state: 'deleted_by_author')

      expect(retried(message)).to have_attributes(status: 'failed', external_error: 'This comment is deleted on the platform.')
      expect(action.reload.outcome).to eq('refused')
      expect(published).to be_empty
    end

    it 'is done when an event showed it meanwhile' do
      action.done!(external_id: '18000000000000900')

      expect(retried(message)).to have_attributes(status: 'sent', source_id: '18000000000000900')
    end

    it 'is looked for under the first-level comment too, when it answered a reply' do
      nested = create(:inclamo_comment, thread: thread, external_id: '18000000000000002', parent_external_id: comment.external_id, written_at: 1.minute.ago)
      stub_graph_silence(:post, "#{nested.external_id}/comments")
      reply = answer(written('It is 49 pounds'))
      expect(Inclamo::CommentAction.public_reply_of(reply)).to have_attributes(comment: nested, outcome: 'unknown')
      # The reply of the first message is known by now.
      action.done!(external_id: '18000000000000899')

      stub_listed("#{nested.external_id}/comments")
      stub_listed(replies_path, on_platform)
      expect(retried(reply)).to have_attributes(status: 'sent', source_id: '18000000000000900')
    end
  end

  describe 'a run that stopped in the middle' do
    let(:message) { written }
    let!(:left) { Inclamo::CommentAction.begin!(comment: comment, kind: 'public_reply', user: agent, message: message, content: 'It is 49 pounds') }

    it 'is left alone while it may be at work, and looked at again later' do
      stub_reply

      expect { answer(message) }.to have_enqueued_job(SendReplyJob).with(message.id)
        .at(be_within(1.minute).of(Inclamo::CommentAction::AT_WORK_FOR.from_now))
      expect(published).to be_empty

      left.update_columns(updated_at: 11.minutes.ago)
      stub_listed(replies_path)
      expect(answer(message)).to have_attributes(status: 'sent', source_id: '18000000000000900')
      expect(published.size).to eq(1)
    end

    it 'counts as unknown when something else than the platform failed after the call' do
      stub_reply
      left.destroy!
      allow_any_instance_of(Inclamo::Comments::FacebookClient).to receive(:reply).and_raise(IOError, 'It is 49 pounds') # rubocop:disable RSpec/AnyInstance
      allow(Rails.logger).to receive(:error)

      expect(answer(message)).to have_attributes(status: 'failed', external_error: a_string_starting_with('The platform did not answer'))
      expect(action.outcome).to eq('unknown')
      expect(Rails.logger).to have_received(:error).with("[inclamo comments] reply #{message.id} stopped in the middle: IOError")
    end
  end
end
