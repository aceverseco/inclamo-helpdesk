# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')
require Rails.root.join('custom/spec/support/page_subscription_stub')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# The accounts of comments and their inboxes, in step with the Pages connected
# in Chatwoot and with the switches (capability social-comments).
RSpec.describe Inclamo::Comments::Connections do
  include MetaCommentsStubs
  include PageSubscriptionStub
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:person) { create(:user, account: account, role: :agent) }
  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:instagram_id) { MetaCommentsStubs::INSTAGRAM_ID }
  let!(:subscription) { stub_page_subscription }

  around { |example| with_comments_on { example.run } }

  before { stub_instagram_name }

  def record_of(platform, external_id = nil)
    Inclamo::CommentAccount.find_by!(platform: platform, external_id: external_id || (platform == 'facebook' ? page_id : instagram_id))
  end

  def own_sign_in(owner, instagram_id: MetaCommentsStubs::INSTAGRAM_ID)
    stub_request(:any, %r{\Ahttps://graph\.instagram\.com/}).to_return(status: 200, body: '{}')
    channel = Channel::Instagram.create!(account: owner, instagram_id: instagram_id, access_token: 'instagram-token-for-specs',
                                         expires_at: 60.days.from_now, provider_name: 'example.store')
    owner.inboxes.create!(name: 'example.store', channel: channel)
  end

  # Chatwoot's mark on a Page whose token it could not use.
  def needs_sign_in!(inbox)
    allow(AdministratorNotifications::ChannelNotificationsMailer).to receive(:with).and_return(double.as_null_object)
    inbox.channel.prompt_reauthorization!
  end

  # What a new sign-in does in Chatwoot.
  def sign_in_again!(inbox, token: 'new-page-token-for-specs')
    inbox.channel.update!(page_access_token: token)
    inbox.channel.reauthorized!
  end

  describe 'a connected Page' do
    let!(:inbox) { connect_page(account).tap { |inbox| inbox.add_members([person.id]) } }

    it "gets an inbox for its comments and one for its Instagram account's, with its members, named after each" do
      freeze_time do
        described_class.sync_inbox(inbox)

        facebook = record_of('facebook')
        instagram = record_of('instagram')
        expect(facebook).to have_attributes(account: account, direct_inbox: inbox, receiving?: true, started_at: Time.current, stopped_reason: nil)
        expect([facebook, instagram].map { |record| record.inbox.name }).to eq(['Comments · Example Store', 'Comments · example.store'])
        expect([facebook, instagram].map { |record| [record.inbox.channel_type, record.inbox.members.to_a] }).to eq([['Channel::Api', [person]]] * 2)
      end
    end

    it 'is asked for once, however often it is brought in step' do
      2.times { described_class.sync_all }

      expect(Inclamo::CommentAccount.count).to eq(2)
      expect(account.inboxes.count).to eq(3)
      expect(subscription.sent.size).to eq(1)
    end

    it 'is named by the Page itself when Chatwoot knows its name, and by the Page when Instagram does not answer' do
      inbox.channel.update!(provider_name: 'Example Lamps')
      stub_graph(:get, instagram_id, graph_error(10), status: 403)

      described_class.sync_inbox(inbox)

      expect(record_of('facebook').inbox.name).to eq('Comments · Example Lamps')
      expect(record_of('instagram').inbox.name).to eq('Comments · Example Lamps (Instagram)')
    end

    it 'has comments on the platforms that are on only' do
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { described_class.sync_all }

      expect(Inclamo::CommentAccount.pluck(:platform)).to eq(['instagram'])
      expect(subscription).to have_attributes(sent: [], reads: 0)
    end

    it 'has none for a store the installation does not offer them to' do
      with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0') { described_class.sync_all }

      expect(Inclamo::CommentAccount.count).to eq(0)
      expect(account.inboxes.count).to eq(1)
    end

    it 'starts once the platform is turned on, for a Page connected before' do
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil) { described_class.sync_all }
      expect(Inclamo::CommentAccount.count).to eq(0)

      Inclamo::Comments::SyncConnectionsJob.perform_now

      expect(record_of('facebook')).to be_receiving
      expect(subscription.fields).to eq([*PageSubscriptionStub::MESSAGES, 'feed'])
    end

    it 'does not hold the others when it fails' do
      other = connect_page(create(:account), page_id: '100000000000002', instagram_id: nil)
      stub_page_subscription(page_id: '100000000000002')
      allow(Inclamo::Comments::Mapping).to receive(:create_inbox!).and_wrap_original do |original, record|
        raise ActiveRecord::StatementInvalid, 'no' if record.account_id == account.id

        original.call(record)
      end

      described_class.sync_all

      expect(record_of('facebook').inbox).to be_nil
      expect(record_of('facebook', '100000000000002')).to have_attributes(receiving?: true, direct_inbox: other)
    end

    describe 'that a second store connects too' do
      let(:second) { create(:account) }
      let(:rows) { Inclamo::CommentAccount.where(account: second).order(:platform) }

      it 'keeps its comments in the store that has them, and tells the second one, until the first lets it go' do
        described_class.sync_inbox(inbox)
        described_class.sync_inbox(connect_page(second))

        expect(rows.map { |row| [row.receiving?, row.stopped_reason, row.inbox_id] }).to eq([[false, 'held_elsewhere', nil]] * 2)
        expect(Inclamo::CommentAccount.where(account: account)).to all(be_receiving)
        expect(second.inboxes.count).to eq(1)

        %w[facebook instagram].each { |platform| Inclamo::CommentAccount.find_by!(account: account, platform: platform).inbox.destroy! }
        inbox.destroy!
        described_class.sync_all
        expect(rows.reload).to all(be_receiving)
      end

      it 'is asked for its feed again by the store that has its comments, since Chatwoot subscribed it anew without it' do
        travel_to(1.hour.ago) { described_class.sync_inbox(inbox) }
        subscription.fields = PageSubscriptionStub::MESSAGES
        other = connect_page(second)

        2.times { described_class.sync_all }
        expect(subscription.fields).to include('feed')
        expect(subscription.sent.size).to eq(2)

        # And when the second store lets the Page go.
        subscription.fields = []
        travel(1.minute)
        other.destroy!
        described_class.sync_all
        expect(subscription.fields).to include('feed', 'messages')
      end
    end

    it 'does not get the comments of a Page whose id was given with a token of another one, and holds them up for nobody' do
      stub_token_owner('foreign-token-for-specs' => '100000000000009')
      stranger = create(:account)
      described_class.sync_inbox(connect_page(stranger, token: 'foreign-token-for-specs'))

      expect(Inclamo::CommentAccount.where(account: stranger).map { |row| [row.receiving?, row.stopped_reason, row.confirmed_at] })
        .to eq([[false, 'page_sign_in', nil]] * 2)
      expect(subscription).to have_attributes(sent: [], reads: 0)
      expect(stranger.inboxes.count).to eq(1)

      described_class.sync_inbox(inbox)
      expect(Inclamo::CommentAccount.where(account: account)).to all(be_receiving)
      described_class.sync_all
      expect(Inclamo::CommentAccount.where(account: stranger).pluck(:stopped_reason)).to eq(%w[held_elsewhere held_elsewhere])
    end

    it 'waits for Facebook to confirm it, and is asked about again: with the next run after no answer, in an hour or after a sign-in when it is refused' do
      travel(1.minute)
      stub_graph(:get, 'me', {}, status: 503)
      described_class.sync_all
      expect(record_of('facebook')).to have_attributes(receiving?: false, stopped_reason: 'not_confirmed', inbox_id: nil)

      asked = []
      stub_graph(:get, 'me', graph_error(190), status: 400, seen: asked)
      3.times { described_class.sync_all }
      expect(record_of('instagram').stopped_reason).to eq('page_sign_in')
      expect(asked.size).to eq(1)
      travel(61.minutes)
      described_class.sync_all
      expect(asked.size).to eq(2)

      stub_token_owner
      travel(1.minute)
      sign_in_again!(inbox)
      described_class.sync_all
      expect(%w[facebook instagram].map { |platform| record_of(platform) }).to all(be_receiving)
    end
  end

  it 'settles a private message whose process stopped in the middle as unknown, and leaves one on its way' do
    left, waiting = Array.new(2) { Inclamo::CommentAction.begin!(comment: create(:inclamo_comment), kind: 'private_message', content: 'Here is the lamp') }
    left.update_columns(updated_at: 11.minutes.ago)

    described_class.sync_all

    expect(left.reload).to have_attributes(outcome: 'unknown', comment: have_attributes(private_message_state: 'unknown'))
    expect(waiting.reload).to have_attributes(outcome: 'pending', comment: have_attributes(private_message_state: 'sending'))
  end

  it "is brought in step by the job a new Page's inbox asks for, before the next run for all" do
    perform_enqueued_jobs(only: Inclamo::Comments::SyncInboxJob) { connect_page(account) }

    expect(record_of('facebook')).to be_receiving
  end

  describe 'the members of the comments inboxes' do
    let(:late) { create(:user, account: account, role: :agent) }
    let(:only_comments) { create(:user, account: account, role: :agent) }
    let!(:inbox) { connect_page(account) }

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

      described_class.sync_inbox(connect_page(account))

      record = record_of('facebook')
      expect(AgentBotInbox.pluck(:inbox_id)).to eq([website.id])
      expect(connection.reload.answering_inbox_ids).to eq([website.id])
      expect(told).not_to have_been_requested
      thread = create(:inclamo_comment_thread, commented_post: create(:inclamo_comment_post, comment_account: record))
      expect(thread.conversation).to have_attributes(status: 'open', assignee_agent_bot_id: nil)
    end
  end

  describe 'a stop' do
    let!(:inbox) { connect_page(account) }
    let(:stopped_at) { Time.zone.local(2026, 12, 20, 10) }

    before { travel_to(stopped_at - 1.day) { described_class.sync_inbox(inbox) } }

    it "comes with the deletion of the Page's inbox, says why and since when, and keeps the comments inbox" do
      travel_to(stopped_at) { inbox.destroy! }

      %w[facebook instagram].each do |platform|
        expect(record_of(platform)).to have_attributes(receiving?: false, stopped_reason: 'inbox_deleted', unread_since: stopped_at, direct_inbox_id: nil,
                                                       subscription: nil, started_at: nil, inbox: be_present)
      end

      # The Page connected again carries on in the same inboxes, as a new start.
      comments = record_of('facebook').inbox
      again = connect_page(account).tap { |one| one.add_members([person.id]) }
      travel_to(stopped_at + 1.day) { described_class.sync_all }
      expect(record_of('facebook')).to have_attributes(receiving?: true, inbox: comments, direct_inbox: again, stopped_reason: nil, unread_since: nil,
                                                       started_at: stopped_at + 1.day, subscription: 'subscribed')
      expect(comments.reload.members).to eq([person])
    end

    it 'comes with a Page that needs a new sign-in, and goes with the sign-in' do
      needs_sign_in!(inbox)
      travel_to(stopped_at) { described_class.sync_all }
      travel_to(stopped_at + 10.minutes) { described_class.sync_all }

      expect(record_of('facebook')).to have_attributes(receiving?: false, stopped_reason: 'page_sign_in', unread_since: stopped_at)
      expect(record_of('instagram').stopped_reason).to eq('page_sign_in')
      expect(subscription.sent.size).to eq(1)

      sign_in_again!(inbox)
      described_class.sync_all
      # Comments written meanwhile still open conversations.
      expect(record_of('facebook')).to have_attributes(receiving?: true, unread_since: nil, started_at: stopped_at - 1.day)
      expect(record_of('instagram')).to be_receiving
    end

    it "comes when Facebook refuses the Page's token, although Chatwoot has not noticed yet" do
      sign_in_again!(inbox)
      refuse_page_subscription(190, status: 400)
      travel_to(stopped_at + 1.year) { described_class.sync_all }

      expect(%w[facebook instagram].map { |platform| record_of(platform).stopped_reason }).to eq(%w[page_sign_in page_sign_in])
      # Direct messages are Chatwoot's: comments do not put its mark on the Page.
      expect(inbox.channel.reauthorization_required?).to be(false)

      stub_page_subscription
      travel_to(stopped_at + 1.year + 5.minutes) { described_class.sync_all }
      expect(record_of('facebook').stopped_reason).to eq('page_sign_in')
      travel_to(stopped_at + 1.year + 65.minutes) { described_class.sync_all }
      expect(%w[facebook instagram].map { |platform| record_of(platform).receiving? }).to eq([true, true])
    end

    it 'comes when the installation turns the platform off, takes the feed back and starts anew when it is turned on' do
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { travel_to(stopped_at) { described_class.sync_all } }
      expect(record_of('facebook')).to have_attributes(stopped_reason: 'not_offered', subscription: nil, started_at: nil)
      expect(record_of('instagram')).to be_receiving
      expect(subscription.fields).to eq(PageSubscriptionStub::MESSAGES)

      travel_to(stopped_at + 1.day) { described_class.sync_all }
      expect(record_of('facebook')).to have_attributes(receiving?: true, subscription: 'subscribed', started_at: stopped_at + 1.day)
      expect(subscription.fields).to eq([*PageSubscriptionStub::MESSAGES, 'feed'])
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

    it 'comes when the store leaves the list' do
      with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0') { described_class.sync_all }

      expect(Inclamo::CommentAccount.pluck(:stopped_reason)).to eq(%w[not_offered not_offered])
      expect(subscription.fields).to eq(PageSubscriptionStub::MESSAGES)
    end

    it 'comes to an Instagram account the Page is no longer linked to, and the new one is taken' do
      stub_instagram_name('new.store', instagram_id: '17840000000000002')
      inbox.channel.update!(instagram_id: '17840000000000002')

      described_class.sync_all

      expect(record_of('instagram')).to have_attributes(receiving?: false, stopped_reason: 'instagram_unlinked')
      expect(record_of('instagram', '17840000000000002')).to have_attributes(receiving?: true, name: 'new.store')

      stub_page_subscription(page_id: '100000000000002')
      described_class.sync_inbox(connect_page(account, page_id: '100000000000002'))
      expect(record_of('instagram')).to have_attributes(receiving?: true, stopped_reason: nil)
    end
  end

  describe 'the deletion of a comments inbox' do
    let!(:inbox) { connect_page(account) }

    before { described_class.sync_inbox(inbox) }

    it 'turns the account off, so that it is not made again, until the switch is turned on' do
      record_of('facebook').inbox.destroy!
      described_class.sync_all

      expect(record_of('facebook')).to have_attributes(enabled: false, inbox_id: nil, subscription: nil, stopped_reason: nil)
      expect(subscription.fields).to eq(PageSubscriptionStub::MESSAGES)

      described_class.switch(record_of('facebook'), true)
      expect(record_of('facebook')).to have_attributes(receiving?: true, subscription: 'subscribed')
    end

    it "lets the Page go when its own inbox is deleted too, so that another store may connect it" do
      record_of('facebook').inbox.destroy!
      inbox.destroy!
      record_of('instagram').inbox.destroy!

      expect(Inclamo::CommentAccount.count).to eq(0)
      second = create(:account)
      described_class.sync_inbox(connect_page(second))
      expect(record_of('facebook')).to have_attributes(account: second, receiving?: true)
    end
  end

  it 'leaves the deletion of any other inbox alone' do
    create(:inclamo_comment_account, :with_inbox)

    expect { create(:inbox, account: account).destroy! }.not_to(change { Inclamo::CommentAccount.pluck(:id, :inbox_id, :enabled, :stopped_reason) })
  end

  describe "an Instagram account connected with Instagram's own sign-in" do
    it 'has no comments and says that they need its Page, until the Page is connected' do
      alone = own_sign_in(account)
      described_class.sync_all

      record = record_of('instagram')
      expect(record).to have_attributes(name: 'example.store', inbox_id: nil, direct_inbox: alone, receiving?: false, stopped_reason: 'instagram_sign_in')
      expect(account.inboxes.count).to eq(1)

      inbox = connect_page(account)
      described_class.sync_inbox(inbox)
      described_class.sync_all
      expect(record.reload).to have_attributes(direct_inbox: inbox, receiving?: true, stopped_reason: nil)
      expect(record.inbox.name).to eq('Comments · example.store')
    end

    it 'is forgotten with its inbox' do
      own_sign_in(account)
      described_class.sync_all

      account.inboxes.first.destroy!

      expect(Inclamo::CommentAccount.count).to eq(0)
    end
  end

  describe "the store's own switch" do
    let!(:inbox) { connect_page(account) }

    before { travel_to(2.days.ago) { described_class.sync_inbox(inbox) } }

    it 'stops one account, takes its feed back and keeps messages, its inbox and the other account' do
      record = record_of('facebook')
      record.update!(read_failures: 3, read_failing_since: 1.hour.ago, read_error: '1')

      expect(described_class.switch(record, false))
        .to have_attributes(enabled: false, receiving?: false, subscription: nil, unread_since: nil, inbox: be_present, stopped_reason: nil)
      expect(subscription.fields).to eq(PageSubscriptionStub::MESSAGES)
      expect(record_of('instagram')).to be_receiving

      described_class.sync_all
      expect(record.reload).to have_attributes(enabled: false, started_at: nil)
    end

    it 'starts it anew when it is turned on' do
      record = described_class.switch(record_of('facebook'), false)

      freeze_time { expect(described_class.switch(record, true)).to have_attributes(receiving?: true, subscription: 'subscribed', started_at: Time.current) }
      expect(subscription.fields).to eq([*PageSubscriptionStub::MESSAGES, 'feed'])
    end

    it 'changes nothing when it is as asked already' do
      record = record_of('facebook')

      expect { described_class.switch(record, true) }.not_to(change { [record.reload.started_at, subscription.reads] })
    end
  end

  describe 'a check an administrator asks for' do
    let!(:inbox) { connect_page(account) }

    it 'asks Facebook again after a refusal, and has the account read' do
      refuse_page_subscription(200)
      described_class.sync_inbox(inbox)
      expect(record_of('facebook')).to have_attributes(subscription: 'refused', subscription_error: 'permission_missing', unread_since: be_present)

      stub_page_subscription
      described_class.sync_all
      expect(record_of('facebook').subscription).to eq('refused')

      expect { described_class.recheck(record_of('facebook')) }.to have_enqueued_job(Inclamo::Comments::PollAccountJob).with(record_of('facebook').id)
      expect(record_of('facebook')).to have_attributes(subscription: 'subscribed', subscription_error: nil, unread_since: nil)
    end

    it 'asks nobody about an account without its Page' do
      described_class.sync_inbox(inbox)
      inbox.destroy!

      expect { described_class.recheck(record_of('facebook')) }.not_to have_enqueued_job(Inclamo::Comments::PollAccountJob)
      expect(record_of('facebook').stopped_reason).to eq('inbox_deleted')
    end
  end
end
