# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The accounts of comments and their inboxes, in step with what administrators
# set up (capability meta-comment-access), with the connected Pages and with the
# switches (capability social-comments).
RSpec.describe Inclamo::Comments::Connections do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:person) { create(:user, account: account, role: :agent) }
  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }

  around { |example| with_comments_on { example.run } }

  before { stub_instagram_name }

  def record_of(platform, external_id = nil)
    Inclamo::CommentAccount.find_by!(platform: platform, external_id: external_id || (platform == 'facebook' ? page_id : instagram_id))
  end

  # Chatwoot's mark on a Page whose token it could not use.
  def needs_sign_in!(inbox)
    allow(AdministratorNotifications::ChannelNotificationsMailer).to receive(:with).and_return(double.as_null_object)
    inbox.channel.prompt_reauthorization!
  end

  # A connected Page with the comments of both of its platforms set up.
  def page_with_comments(owner = account, **)
    connect_page(owner, **).tap { |inbox| set_up_everything(inbox) }
  end

  describe 'a Page with its comments set up' do
    let!(:inbox) { page_with_comments.tap { |inbox| inbox.add_members([person.id]) } }

    it "gets an inbox for its comments and one for its Instagram account's, with its members, named after each" do
      described_class.sync_inbox(inbox)

      facebook = record_of('facebook')
      instagram = record_of('instagram')
      expect(facebook).to have_attributes(account: account, direct_inbox: inbox, receiving?: true, stopped_reason: nil)
      expect([facebook, instagram].map { |record| record.inbox.name }).to eq(['Comments · Example Store', 'Comments · example.store'])
      expect([facebook, instagram].map { |record| [record.inbox.channel_type, record.inbox.members.to_a] }).to eq([['Channel::Api', [person]]] * 2)
    end

    it 'receives what is written after the setup, however long the first run takes to come' do
      set_up_at = facebook_setup(inbox).activated_at

      travel(4.minutes) { described_class.sync_all }

      expect(record_of('facebook').started_at).to eq(set_up_at)
    end

    it 'is made once, however often it is brought in step' do
      2.times { described_class.sync_all }

      expect(Inclamo::CommentAccount.count).to eq(2)
      expect(account.inboxes.count).to eq(3)
    end

    it 'has its subscription looked after by the setup alone: nothing of it is asked or written here' do
      described_class.sync_all

      expect(a_request(:any, %r{/#{page_id}/subscribed_apps})).not_to have_been_made
      expect(Inclamo::CommentAccount.pluck(:subscription, :subscription_checked_at)).to eq([[nil, nil]] * 2)
    end

    it 'is named by the Page itself when Chatwoot knows its name, and by the Page when Instagram does not answer' do
      inbox.channel.update!(provider_name: 'Example Lamps')
      stub_graph(:get, instagram_id, graph_error(10), status: 403)

      described_class.sync_inbox(inbox)

      expect(record_of('facebook').inbox.name).to eq('Comments · Example Lamps')
      expect(record_of('instagram').inbox.name).to eq('Comments · Example Lamps (Instagram)')
    end

    it 'has none in a store the installation does not offer them to, and starts once it does' do
      [{ INCLAMO_META_COMMENT_ACCOUNTS: '0' }, { INCLAMO_META_COMMENT_ACCOUNTS: nil }].each do |env|
        with_comments_on(**env) { described_class.sync_all }
        expect([Inclamo::CommentAccount.count, account.inboxes.count]).to eq([0, 1])
      end

      Inclamo::Comments::SyncConnectionsJob.perform_now
      expect(record_of('facebook')).to be_receiving
    end

    it 'does not hold the others when it fails' do
      other = page_with_comments(create(:account), page_id: '100000000000002', instagram_id: nil)
      allow(Inclamo::Comments::Mapping).to receive(:create_inbox!).and_wrap_original do |original, record|
        raise ActiveRecord::StatementInvalid, 'no' if record.account_id == account.id

        original.call(record)
      end

      described_class.sync_all

      expect(record_of('facebook').inbox).to be_nil
      expect(record_of('facebook', '100000000000002')).to have_attributes(receiving?: true, direct_inbox: other)
    end

    it 'keeps its comments in the store that has them when a second one sets it up too, until the first lets it go' do
      described_class.sync_inbox(inbox)
      second = create(:account)
      described_class.sync_inbox(page_with_comments(second))
      rows = Inclamo::CommentAccount.where(account: second).order(:platform)

      expect(rows.map { |row| [row.receiving?, row.stopped_reason, row.inbox_id] }).to eq([[false, 'held_elsewhere', nil]] * 2)
      expect(Inclamo::CommentAccount.where(account: account)).to all(be_receiving)
      expect(second.inboxes.count).to eq(1)

      travel(1.hour)
      # The Page's subscription stays, for the second.
      stub_graph(:get, "#{MetaCommentsStubs::PAGE_ID}/subscribed_apps", { data: [] })
      stub_request(:post, %r{/#{MetaCommentsStubs::PAGE_ID}/subscribed_apps}).to_return(status: 200, body: '{"success":true}')
      inbox.destroy!
      described_class.sync_all
      # As a new start: what the first store received stays with it.
      expect(rows.reload).to all(have_attributes(receiving?: true, started_at: be > 1.minute.ago))
    end
  end

  it 'has nothing for what was not set up: a Page connected only, or its Instagram account beside it' do
    described_class.sync_inbox(connect_page(account))
    expect(Inclamo::CommentAccount.count).to eq(0)

    set_up_comments(account.inboxes.first, activated_at: Time.current)
    described_class.sync_all
    expect(Inclamo::CommentAccount.pluck(:platform)).to eq(['facebook'])
  end

  it 'is brought in step by the job a setup asks for, before the next run for all' do
    perform_enqueued_jobs(only: Inclamo::Comments::SyncInboxJob) { page_with_comments }

    expect(record_of('facebook')).to be_receiving
  end

  it 'settles a private message whose process stopped in the middle as unknown, and leaves one on its way' do
    left, waiting = Array.new(2) { Inclamo::CommentAction.begin!(comment: create(:inclamo_comment), kind: 'private_message', content: 'Here is the lamp') }
    left.update_columns(updated_at: 11.minutes.ago)

    described_class.sync_all

    expect(left.reload).to have_attributes(outcome: 'unknown', comment: have_attributes(private_message_state: 'unknown'))
    expect(waiting.reload).to have_attributes(outcome: 'pending', comment: have_attributes(private_message_state: 'sending'))
  end

  describe 'the members of the comments inboxes' do
    let(:late) { create(:user, account: account, role: :agent) }
    let(:only_comments) { create(:user, account: account, role: :agent) }
    let!(:inbox) { page_with_comments }

    before { described_class.sync_inbox(inbox) }

    it "follow the Page's inbox, whose members Chatwoot asks for after it made the inbox" do
      comments = record_of('facebook').inbox
      comments.add_members([only_comments.id])

      inbox.add_members([person.id, late.id])
      expect(comments.reload.members).to contain_exactly(only_comments, person, late)
      expect(record_of('instagram').inbox.members).to contain_exactly(person, late)

      inbox.remove_members([late.id])
      expect(comments.reload.members).to contain_exactly(only_comments, person)
    end

    it "stay when the Page's inbox is deleted" do
      inbox.add_members([person.id])

      perform_enqueued_jobs(only: ActiveRecord::DestroyAssociationAsyncJob) { inbox.destroy! }

      expect(record_of('facebook').inbox.members).to eq([person])
    end
  end

  describe 'who answers' do
    include AiServiceStubs

    it 'is the team: the AI agent is not given the inboxes, and no conversation waits for it' do
      resolve_ai_service_publicly
      website = create(:inbox, account: account)
      connection = connect_ai_agent(account, [website])
      told = stub_ai_inbox_change

      described_class.sync_inbox(page_with_comments)

      record = record_of('facebook')
      expect(AgentBotInbox.pluck(:inbox_id)).to eq([website.id])
      expect(connection.reload.answering_inbox_ids).to eq([website.id])
      expect(told).not_to have_been_requested
      thread = create(:inclamo_comment_thread, commented_post: create(:inclamo_comment_post, comment_account: record))
      expect(thread.conversation).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
    end
  end

  describe 'a stop' do
    let(:stopped_at) { Time.zone.local(2026, 12, 20, 10) }
    let!(:inbox) { travel_to(stopped_at - 1.day) { page_with_comments.tap { |inbox| described_class.sync_inbox(inbox) } } }

    it "comes with the deletion of the Page's inbox, says why and since when, and keeps the comments inbox until the Page is set up anew" do
      travel_to(stopped_at) { inbox.destroy! }

      %w[facebook instagram].each do |platform|
        expect(record_of(platform)).to have_attributes(receiving?: false, stopped_reason: 'inbox_deleted', unread_since: stopped_at, direct_inbox_id: nil,
                                                       started_at: nil, inbox: be_present)
      end

      comments = record_of('facebook').inbox
      again = connect_page(account).tap { |one| one.add_members([person.id]) }
      described_class.sync_all
      expect(record_of('facebook')).to have_attributes(receiving?: false, stopped_reason: 'inbox_deleted')

      travel_to(stopped_at + 1.day) { set_up_everything(again) }
      travel_to(stopped_at + 1.day + 4.minutes) { described_class.sync_all }
      expect(record_of('facebook')).to have_attributes(receiving?: true, inbox: comments, direct_inbox: again, stopped_reason: nil, unread_since: nil,
                                                       started_at: stopped_at + 1.day)
      expect(comments.reload.members).to eq([person])
    end

    it 'comes with a Page that needs a new sign-in, and goes with the sign-in' do
      needs_sign_in!(inbox)
      travel_to(stopped_at) { described_class.sync_all }
      travel_to(stopped_at + 10.minutes) { described_class.sync_all }

      expect(record_of('facebook')).to have_attributes(receiving?: false, stopped_reason: 'page_sign_in', unread_since: stopped_at)
      expect(record_of('instagram').stopped_reason).to eq('page_sign_in')

      inbox.channel.reauthorized!
      described_class.sync_all
      # Comments written meanwhile still open conversations.
      expect(record_of('facebook')).to have_attributes(receiving?: true, unread_since: nil, started_at: stopped_at - 1.day)
      expect(record_of('instagram')).to be_receiving
    end

    it "comes when Meta refused the Page's token for its subscription, although Chatwoot has not noticed yet" do
      setups = Inclamo::MetaCommentSource.where(inbox: inbox)
      setups.each { |setup| setup.update!(subscription_status: 'failed', subscription_problem: 'reconnect') }
      travel_to(stopped_at) { described_class.sync_all }
      expect(%w[facebook instagram].map { |platform| record_of(platform).stopped_reason }).to eq(%w[page_sign_in page_sign_in])

      setups.each { |setup| setup.update!(subscription_status: 'active', subscription_problem: nil) }
      described_class.sync_all
      expect(%w[facebook instagram].map { |platform| record_of(platform).receiving? }).to eq([true, true])
    end

    it 'comes with a setup that is gone' do
      facebook_setup(inbox).destroy!
      described_class.sync_all

      expect(record_of('facebook').stopped_reason).to eq('not_set_up')
      expect(record_of('instagram')).to be_receiving
    end

    it 'comes when the store leaves the list, and it starts anew when it is back' do
      with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: '0') { travel_to(stopped_at) { described_class.sync_all } }
      expect(record_of('facebook')).to have_attributes(stopped_reason: 'not_offered', stopped_at: stopped_at, started_at: nil)

      travel_to(stopped_at + 1.day) { described_class.sync_all }
      expect(record_of('facebook')).to have_attributes(receiving?: true, started_at: stopped_at + 1.day)
    end

    it 'comes when the store removed the app: nothing is received or read, and it starts anew once the account is back' do
      account.update!(status: :suspended)
      expect(Inclamo::CommentAccount.receiving('facebook')).to be_empty
      expect(record_of('facebook')).not_to be_receiving
      travel_to(stopped_at) { described_class.sync_all }
      expect(record_of('facebook')).to have_attributes(stopped_reason: 'not_offered', stopped_at: stopped_at, started_at: nil)

      account.update!(status: :active)
      travel_to(stopped_at + 1.day) { described_class.sync_all }

      expect(record_of('facebook')).to have_attributes(receiving?: true, started_at: stopped_at + 1.day)
    end

    it 'comes to an Instagram account the Page is no longer linked to, and goes once another Page of the store has it' do
      inbox.channel.update!(instagram_id: '17840000000000002')
      travel_to(stopped_at) { described_class.sync_all }
      expect(record_of('instagram')).to have_attributes(receiving?: false, stopped_reason: 'instagram_unlinked')

      other = connect_page(account, page_id: '100000000000002')
      travel_to(stopped_at + 1.day) { described_class.sync_all }
      expect(record_of('instagram')).to have_attributes(receiving?: true, direct_inbox: other, stopped_reason: nil, started_at: stopped_at + 1.day)
    end
  end

  describe 'the deletion of a comments inbox' do
    let!(:inbox) { page_with_comments }

    before { described_class.sync_inbox(inbox) }

    it 'turns the account off, so that it is not made again, until the switch is turned on' do
      record_of('facebook').inbox.destroy!
      described_class.sync_all

      expect(record_of('facebook')).to have_attributes(enabled: false, inbox_id: nil, stopped_reason: nil)

      described_class.switch(record_of('facebook'), true)
      expect(record_of('facebook')).to be_receiving
    end

    it 'leaves nothing of the Page once its own inbox is deleted too' do
      record_of('facebook').inbox.destroy!
      inbox.destroy!
      record_of('instagram').inbox.destroy!

      expect(Inclamo::CommentAccount.count).to eq(0)
    end
  end

  it 'leaves the deletion of any other inbox alone' do
    create(:inclamo_comment_account, :with_inbox)

    expect { create(:inbox, account: account).destroy! }.not_to(change { Inclamo::CommentAccount.pluck(:id, :inbox_id, :enabled, :stopped_reason) })
  end

  describe "the store's own switch" do
    let!(:inbox) { travel_to(2.days.ago) { page_with_comments.tap { |inbox| described_class.sync_inbox(inbox) } } }

    it 'stops one account and keeps its setup, its inbox and the other account' do
      record = record_of('facebook')
      record.update!(read_failures: 3, read_failing_since: 1.hour.ago, read_error: '1')

      expect(described_class.switch(record, false))
        .to have_attributes(enabled: false, receiving?: false, unread_since: nil, inbox: be_present, stopped_reason: nil, setup: be_present)
      expect(record_of('instagram')).to be_receiving

      described_class.sync_all
      expect(record.reload).to have_attributes(enabled: false, started_at: nil, direct_inbox: inbox)
    end

    it 'starts it anew when it is turned on' do
      record = described_class.switch(record_of('facebook'), false)

      freeze_time { expect(described_class.switch(record, true)).to have_attributes(receiving?: true, started_at: Time.current) }
    end

    it 'changes nothing when it is as asked already' do
      record = record_of('facebook')

      expect { described_class.switch(record, true) }.not_to(change { record.reload.started_at })
    end
  end

  describe 'a check an administrator asks for' do
    let!(:inbox) { page_with_comments.tap { |inbox| described_class.sync_inbox(inbox) } }

    it 'has the account read, and the subscription brought in order when it is not' do
      expect { described_class.recheck(record_of('facebook')) }.to have_enqueued_job(Inclamo::Comments::PollAccountJob).with(record_of('facebook').id)
      expect(Inclamo::Meta::SubscriptionJob).not_to have_been_enqueued

      facebook_setup(inbox).update!(subscription_status: 'failed', subscription_problem: 'permission')
      expect { described_class.recheck(record_of('facebook')) }.to have_enqueued_job(Inclamo::Meta::SubscriptionJob).with(page_id)
    end

    it 'asks nobody about an account without its Page' do
      inbox.destroy!
      clear_enqueued_jobs

      expect { described_class.recheck(record_of('facebook')) }.not_to have_enqueued_job
      expect(record_of('facebook').stopped_reason).to eq('inbox_deleted')
    end
  end

  def facebook_setup(inbox)
    Inclamo::MetaCommentSource.find_by!(inbox: inbox, network: 'facebook')
  end
end
