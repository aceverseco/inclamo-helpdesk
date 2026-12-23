# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The places where the Comments section reaches into Chatwoot and the
# facebook-messenger library, and what everything else keeps there: direct
# messages, other inboxes, other events.
RSpec.describe 'The hooks of the Comments section' do # rubocop:disable RSpec/DescribeClass
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }
  let(:comment_change) do
    { 'field' => 'feed', 'value' => { 'item' => 'comment', 'verb' => 'add', 'comment_id' => '10_20', 'post_id' => "#{page_id}_10", 'message' => 'How much?',
                                      'from' => { 'id' => '5000000000000001', 'name' => 'Jamie Example' } } }
  end
  let(:messaging) { [{ 'sender' => { 'id' => '5000000000000001' }, 'recipient' => { 'id' => page_id }, 'message' => { 'mid' => 'm_1', 'text' => 'Hello' } }] }

  describe "Facebook's webhook" do
    let(:server) { Facebook::Messenger::Server.new }

    # As the library's server does once it has checked the signature.
    def deliver(*entries)
      server.send(:trigger, { 'object' => 'page', 'entry' => entries })
    end

    before { allow(Facebook::Messenger::Bot).to receive(:receive) }

    it 'hands the comments of the feed to their job, without logging them, and leaves the rest of the feed' do
      with_comments_on do
        post_change = { 'field' => 'feed', 'value' => { 'item' => 'photo', 'verb' => 'add', 'post_id' => "#{page_id}_10" } }
        entry = { 'id' => page_id, 'time' => 1_766_224_800, 'changes' => [comment_change, post_change] }

        expect { deliver(entry) }.to have_enqueued_job(Inclamo::Comments::EventsJob)
          .with('facebook', [{ 'id' => page_id, 'time' => 1_766_224_800, 'changes' => [comment_change] }]).once
        expect(Facebook::Messenger::Bot).not_to have_received(:receive)
        expect(Inclamo::Comments::EventsJob.log_arguments).to be(false)
      end
    end

    it 'gives direct messages to the library as before, on or off, also beside a comment' do
      [{}, { INCLAMO_COMMENTS_FACEBOOK: nil }].each do |env|
        with_comments_on(**env) { deliver({ 'id' => page_id, 'messaging' => messaging }, { 'id' => page_id, 'changes' => [comment_change] }) }
      end

      expect(Facebook::Messenger::Bot).to have_received(:receive).with(messaging.first).twice
    end

    it 'gives direct messages to the library when a comment cannot be taken' do
      allow(Inclamo::Comments::Events).to receive(:take).and_raise(Redis::CannotConnectError, 'How much?')
      allow(Rails.logger).to receive(:error)

      deliver({ 'id' => page_id, 'messaging' => messaging })

      expect(Facebook::Messenger::Bot).to have_received(:receive).with(messaging.first)
      expect(Rails.logger).to have_received(:error).with('[inclamo comments] a Facebook comment event was not taken: Redis::CannotConnectError')
    end

    it 'counts and drops comments while the platform is off' do
      record = create(:inclamo_comment_account, external_id: page_id)

      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) do
        expect { deliver({ 'id' => page_id, 'changes' => [comment_change, comment_change] }) }.not_to have_enqueued_job(Inclamo::Comments::EventsJob)
      end

      expect(record.reload.dropped_events).to eq(2)
    end
  end

  describe "Instagram's webhook job" do
    let(:instagram_change) do
      { 'field' => 'comments',
        'value' => { 'id' => '18000000000000001', 'text' => 'In stock?', 'from' => { 'id' => '6000000000000001', 'username' => 'jamie.example' } } }
    end
    let(:test_event) { instance_double(Instagram::TestEventService, perform: true) }

    before { allow(Instagram::TestEventService).to receive(:new).and_return(test_event) }

    it "hands comments to their job instead of taking them for Meta's test of messages" do
      with_comments_on do
        expect { Webhooks::InstagramEventsJob.perform_now([{ 'id' => instagram_id, 'time' => 1, 'changes' => [instagram_change] }]) }
          .to have_enqueued_job(Inclamo::Comments::EventsJob).with('instagram', [{ 'id' => instagram_id, 'time' => 1, 'changes' => [instagram_change] }])
      end

      expect(Instagram::TestEventService).not_to have_received(:new)
    end

    it 'counts and drops them while the platform is off' do
      record = create(:inclamo_comment_account, :instagram, external_id: instagram_id)

      with_comments_on(INCLAMO_COMMENTS_INSTAGRAM: nil) do
        expect { Webhooks::InstagramEventsJob.perform_now([{ 'id' => instagram_id, 'changes' => [instagram_change] }]) }
          .not_to have_enqueued_job(Inclamo::Comments::EventsJob)
      end

      expect(record.reload.dropped_events).to eq(1)
      expect(Instagram::TestEventService).not_to have_received(:new)
    end

    it "leaves Meta's test of messages and direct messages to Chatwoot" do
      value = { 'sender' => { 'id' => '12334' }, 'recipient' => { 'id' => '23245' }, 'message' => { 'mid' => 'random_mid', 'text' => 'random_text' } }

      with_comments_on do
        Webhooks::InstagramEventsJob.perform_now([{ 'id' => '0', 'changes' => [{ 'field' => 'messages', 'value' => value }] }])
        allow(Channel::Instagram).to receive(:find_by).and_call_original
        Webhooks::InstagramEventsJob.perform_now([{ 'id' => instagram_id, 'messaging' => messaging }])
      end

      expect(Instagram::TestEventService).to have_received(:new).with(value.with_indifferent_access).once
      expect(Channel::Instagram).to have_received(:find_by).with(instagram_id: page_id)
    end

    it 'does not log its arguments, which hold comments' do
      expect(Webhooks::InstagramEventsJob.log_arguments).to be(false)
    end
  end

  it "keeps comments and the text of a private message out of the request log's parameters" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    change = { 'field' => 'comments', 'value' => { 'text' => 'In stock?', 'from' => { 'username' => 'jamie.example' } } }
    logged = filter.filter('entry' => [{ 'id' => instagram_id, 'changes' => [change] }], 'private_text' => 'Here it is', 'content' => 'A message')

    expect(logged['entry'].first).to eq('id' => instagram_id, 'changes' => [{ 'field' => 'comments', 'value' => '[FILTERED]' }])
    expect(logged.values_at('private_text', 'content')).to eq(['[FILTERED]', 'A message'])
  end

  it "keeps the AI agent's words, and those of a person who edited its draft, out of the request log's parameters" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    body = { 'comment_id' => '905', 'action' => 'private_message', 'text' => 'Hi Jamie Example', 'introduction' => 'I am the AI assistant' }

    kept = { 'comment_id' => '905', 'action' => 'private_message', 'text' => '[FILTERED]', 'introduction' => '[FILTERED]' }
    expect(filter.filter(body.merge('ai_comment' => body))).to eq(kept.merge('ai_comment' => kept))
    expect(filter.filter('comment_draft' => { 'text' => 'Yes' }, 'context' => 'kept')).to eq('comment_draft' => { 'text' => '[FILTERED]' }, 'context' => 'kept')
  end

  describe 'the send job' do
    let(:thread) { create(:inclamo_comment_thread) }
    let(:email) { instance_double(Messages::SendEmailNotificationService, perform: true) }

    before { allow(Messages::SendEmailNotificationService).to receive(:new).and_return(email) }

    def outgoing(inbox:, conversation:, **attributes)
      create(:message, account: inbox.account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: 'Yes, it is', **attributes)
    end

    it "gives a comments inbox's messages to the section, and sends no email about them" do
      message = outgoing(inbox: thread.conversation.inbox, conversation: thread.conversation)
      service = instance_double(Inclamo::Comments::ReplyService, perform: true)
      allow(Inclamo::Comments::ReplyService).to receive(:new).with(message: message).and_return(service)

      SendReplyJob.perform_now(message.id)

      expect(service).to have_received(:perform)
      expect(Messages::SendEmailNotificationService).not_to have_received(:new)
    end

    it 'marks a message that is not published as not sent, and leaves a private note' do
      message = outgoing(inbox: thread.conversation.inbox, conversation: thread.conversation)
      note = outgoing(inbox: thread.conversation.inbox, conversation: thread.conversation, private: true)

      [message, note].each { |one| SendReplyJob.perform_now(one.id) }

      expect(message.reload).to have_attributes(status: 'failed', external_error: 'There is no comment left to answer in this conversation.')
      expect(note.reload.status).to eq('sent')
    end

    it "keeps Chatwoot's route for another API inbox" do
      inbox = create(:channel_api, account: thread.account).inbox
      message = outgoing(inbox: inbox, conversation: create(:conversation, account: thread.account, inbox: inbox))
      allow(Inclamo::Comments::ReplyService).to receive(:new)

      SendReplyJob.perform_now(message.id)

      expect(Messages::SendEmailNotificationService).to have_received(:new).with(message: message)
      expect(Inclamo::Comments::ReplyService).not_to have_received(:new)
    end
  end

  describe "the dashboard's configuration" do
    def global_config
      controller = DashboardController.new
      controller.send(:set_global_config)
      controller.instance_variable_get(:@global_config)
    end

    it 'says whether comments are on, and nothing of the app or the list' do
      with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '424242') do
        expect(global_config['INCLAMO_COMMENTS']).to be(true)
        expect(global_config.to_json).not_to match(/#{MetaCommentsStubs::META_APP_SECRET}|424242/)
      end
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil) { expect(global_config['INCLAMO_COMMENTS']).to be(false) }
    end
  end

  describe 'an inbox' do
    let(:account) { create(:account) }

    it "asks for a new Page's accounts of comments only where comments are offered" do
      with_comments_on { expect { connect_page(account) }.to have_enqueued_job(Inclamo::Comments::SyncInboxJob).once }
      with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0') do
        expect { connect_page(account, page_id: '2') }.not_to have_enqueued_job(Inclamo::Comments::SyncInboxJob)
      end
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil) do
        expect { connect_page(account, page_id: '3') }.not_to have_enqueued_job(Inclamo::Comments::SyncInboxJob)
      end
      with_comments_on { expect { create(:channel_api, account: account) }.not_to have_enqueued_job(Inclamo::Comments::SyncInboxJob) }
    end

    it 'tells the section before it is deleted' do
      inbox = connect_page(account)
      allow(Inclamo::Comments::Connections).to receive(:inbox_deleted)

      inbox.destroy!

      expect(Inclamo::Comments::Connections).to have_received(:inbox_deleted).with(inbox)
    end
  end
end
