# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/code_loaded_anew')
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# Meta's own deliveries at the two addresses where private messages arrive,
# signed as Meta signs them.
RSpec.describe "Meta's deliveries with comments", type: :request do
  include CodeLoadedAnew

  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let!(:page) { set_up_comments(inbox) }
  let!(:instagram) { set_up_comments(inbox, network: 'instagram') }
  let(:page_id) { MetaStubs::PAGE_ID }
  let(:instagram_id) { MetaStubs::INSTAGRAM_ID }
  let(:followed) { Inclamo::Meta::CommentEventJob }
  let(:events) { Inclamo::MetaCommentEvent.order(:id).pluck(:network, :comment_id) }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def given_to(job)
    enqueued_jobs.select { |one| one['job_class'] == job.name }.map { |one| ActiveJob::Arguments.deserialize(one['arguments']).first }
  end

  # The database refuses the notices and nothing else.
  def lose_notices
    allow(Inclamo::MetaCommentEvent).to receive(:create_or_find_by!).and_raise(ActiveRecord::StatementInvalid, 'How much?')
  end

  describe 'of Facebook' do
    let(:private_job) { Webhooks::FacebookEventsJob }

    it 'bring the comments of a delivery and its private messages, each on its own way' do
      deliver_to_page(meta_entry(page_id, facebook_change('1001_1'), message: 'Hello'), meta_entry(page_id, facebook_change('1001_2')),
                      meta_entry(page_id, message: 'Are you there?'))

      expect(response).to have_http_status(:ok)
      expect(events).to eq([%w[facebook 1001_1], %w[facebook 1001_2]])
      expect(given_to(followed).size).to eq(2)
      expect(given_to(private_job).map { |message| JSON.parse(message).dig('messaging', 'message', 'text') }).to eq(['Hello', 'Are you there?'])
    end

    it 'are refused without the signature of our app' do
      deliver_to_page(meta_entry(page_id, facebook_change, message: 'Hello'), secret: 'another-secret')

      expect(response).to have_http_status(:bad_request)
      expect([events, given_to(followed), given_to(private_job)]).to all(be_empty)
    end

    it 'bring no comments of a Page nobody set up, nor without the secret of the app, whose signature anybody could make' do
      deliver_to_page(meta_entry('200000000000002', facebook_change))
      expect(response).to have_http_status(:ok)

      use_facebook_app(secret: '')
      deliver_to_page(meta_entry(page_id, facebook_change), secret: '')
      expect([events, given_to(followed)]).to all(be_empty)
    end

    it 'are refused, for Meta to repeat, when the comments cannot be written down' do
      lose_notices
      log = everything_logged { deliver_to_page(meta_entry(page_id, facebook_change)) }

      expect(response).to have_http_status(:service_unavailable)
      expect(log).to include('notices of comments from Facebook were not taken. ActiveRecord::StatementInvalid')
      expect(log).not_to match(/How much|Alice/)
    end

    it 'are taken all the same when private messages came along' do
      lose_notices
      deliver_to_page(meta_entry(page_id, facebook_change), meta_entry(page_id, message: 'Hello'))

      expect(response).to have_http_status(:ok)
      expect(given_to(private_job).size).to eq(1)
    end

    it 'bring a comment once although the code was loaded anew' do
      load_code_anew
      expect(Facebook::Messenger::Server.ancestors.count { |one| one.name == 'Inclamo::Meta::FacebookCommentHook' }).to eq(1)
    end
  end

  describe 'of Instagram' do
    let(:private_job) { Webhooks::InstagramEventsJob }
    let(:others_comment) { meta_entry('99', instagram_change('30')) }

    it "bring the comments of a delivery, and leave the private messages to Chatwoot's job without them" do
      with_both = meta_entry(instagram_id, instagram_change('18'), instagram_change('19', field: 'live_comments'), message: 'Hello')
      alone = meta_entry(instagram_id, message: 'Are you there?')
      deliver_to_instagram(with_both, meta_entry(instagram_id, instagram_change('20')), others_comment, alone)

      expect(response).to have_http_status(:ok)
      expect(events).to eq([%w[instagram 18], %w[instagram 20]])
      expect(given_to(followed).size).to eq(2)
      expect(given_to(private_job).sole).to eq([with_both.except(:changes), alone].map { |entry| JSON.parse(entry.to_json) })
    end

    it 'bring private messages and the test of them as before' do
      test = { id: '0', time: 1, changes: [{ field: 'messages', value: { sender: { id: '1' }, recipient: { id: '2' }, message: { text: 'Test' } } }] }
      deliver_to_instagram(meta_entry(instagram_id, message: 'Hello'), test)
      deliver_to_instagram(test.merge(changes: [*test[:changes], instagram_change('18')]))

      messages, tests = given_to(private_job)
      expect(messages.map { |entry| entry.key?('changes') }).to eq([false, true])
      expect(tests.sole['changes'].pluck('field')).to eq(['messages'])
    end

    it "are not given to Chatwoot's job at all when only comments are in them" do
      deliver_to_instagram(meta_entry(instagram_id, instagram_change('18', field: 'live_comments')), others_comment)

      expect([response.status, response.body]).to eq([200, '"ok"'])
      expect([events, given_to(followed), given_to(private_job)]).to all(be_empty)
    end

    it 'are refused without the signature of our app' do
      deliver_to_instagram(meta_entry(instagram_id, instagram_change, message: 'Hello'), secret: 'another-secret')

      expect(response).to have_http_status(:unauthorized)
      expect([events, given_to(followed), given_to(private_job)]).to all(be_empty)
    end

    it 'are refused, for Meta to repeat, when the comments cannot be written down, and not with private messages' do
      lose_notices
      deliver_to_instagram(meta_entry(instagram_id, instagram_change))
      expect(response).to have_http_status(:service_unavailable)

      deliver_to_instagram(meta_entry(instagram_id, instagram_change, message: 'Hello'))
      expect(response).to have_http_status(:ok)
      expect(given_to(private_job).sole.sole).not_to have_key('changes')
    end

    it 'leave nothing of a comment in the log' do
      log = everything_logged { deliver_to_instagram(meta_entry(instagram_id, instagram_change('18', text: 'A private matter'), message: 'Hello')) }

      expect(log).to include('Webhooks::InstagramController')
      expect(log).not_to match(/A private matter|alice\.a/)
    end
  end

  # An Instagram comment left in would end Chatwoot's job, and the message with it.
  it 'have their private messages arrive in the inbox, whatever comments come along' do
    profile = instance_double(Koala::Facebook::API)
    allow(Koala::Facebook::API).to receive(:new).and_return(profile)
    allow(profile).to receive(:get_object) { |id, *| { 'id' => id, 'name' => 'Jamie Example', 'first_name' => 'Jamie', 'last_name' => 'Example' } }

    perform_enqueued_jobs(only: [Webhooks::FacebookEventsJob, Webhooks::InstagramEventsJob]) do
      deliver_to_page(meta_entry(page_id, facebook_change), meta_entry(page_id, facebook_change('1001_2'), message: 'Hello from Facebook'))
      deliver_to_instagram(meta_entry(instagram_id, instagram_change),
                           meta_entry(instagram_id, instagram_change('19'), message: 'Hello from Instagram'))
    end

    expect(inbox.messages.incoming.pluck(:content)).to eq(['Hello from Facebook', 'Hello from Instagram'])
    expect(events.size).to eq(4)
  end

  it "end in comments and in nothing of Chatwoot's" do
    stub_grants
    stub_meta('1001_1', facebook_comment('1001_1'))
    stub_meta('100000000000001_1001', facebook_post)
    stub_meta('18', instagram_comment('18').merge(media: { id: MetaCommentStubs::MEDIA }))
    stub_meta(MetaCommentStubs::MEDIA, instagram_media)
    counted = [Conversation, Message, Contact, ContactInbox, Inclamo::SlaTimer]

    expect do
      perform_enqueued_jobs do
        2.times { deliver_to_page(meta_entry(page_id, facebook_change)) }
        2.times { deliver_to_instagram(meta_entry(instagram_id, instagram_change('18'))) }
      end
    end.not_to(change { counted.map(&:count) })

    expect(page.comments.pluck(:external_id)).to eq(['1001_1'])
    expect(instagram.comments.pluck(:external_id)).to eq(['18'])
  end
end
