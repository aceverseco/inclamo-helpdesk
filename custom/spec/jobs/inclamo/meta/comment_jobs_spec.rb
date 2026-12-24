# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# The jobs of the schedule for comments (custom/config/overlay.rb).
RSpec.describe 'The scheduled jobs of comments' do # rubocop:disable RSpec/DescribeClass
  let(:account) { create(:account) }
  let(:refresh) { Inclamo::Meta::CommentRefreshJob }

  before { use_facebook_app }

  around { |example| offering_comments { example.run } }

  it 'read every source whose account is offered comments, each in a job of its own' do
    inbox = create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID)
    setups = [set_up_comments(inbox), set_up_comments(inbox, network: 'instagram')]
    set_up_comments(create_page_inbox(create(:account)))

    offering_comments(accounts: account.id) { Inclamo::Meta::CommentRefreshAllJob.perform_now }

    expect(enqueued_jobs.select { |one| one['job_class'] == refresh.name }.pluck('arguments', 'queue_name'))
      .to match_array(setups.map { |setup| [[setup.id], 'low'] })
  end

  it 'stand behind the private messages, as the notices of comments do' do
    expect([refresh, Inclamo::Meta::CommentEventJob].map { |job| job.new(1).queue_name }).to eq(%w[low low])
    expect([Webhooks::FacebookEventsJob, Webhooks::InstagramEventsJob].map { |job| job.new.queue_name }).to eq(%w[default default])
  end

  it 'refresh a source, unless it is gone' do
    setup = set_up_comments(create_page_inbox(account))
    stub_grants
    stub_facebook_posts(facebook_post(comments: [facebook_comment('1001_1')]))

    refresh.perform_now(setup.id)
    refresh.perform_now(0)

    expect(setup.comments.pluck(:external_id)).to eq(['1001_1'])
  end

  it 'clear away the notices older than a week' do
    notice = lambda do |id, came|
      Inclamo::MetaCommentEvent.create!(network: 'facebook', source_id: '1', comment_id: id, verb: 'written', sent_at: came, created_at: came)
    end
    notice.call('1', 8.days.ago)
    notice.call('2', 6.days.ago)

    Inclamo::Meta::CommentEventCleanupJob.perform_now

    expect(Inclamo::MetaCommentEvent.pluck(:comment_id)).to eq(['2'])
  end
end
