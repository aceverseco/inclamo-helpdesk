# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The reading of a TikTok account's posts beside its events: every ten minutes,
# the posts of the last 30 days (docs/behavior/social-comments/spec.md).
RSpec.describe Inclamo::Comments::Receiving::Poll do
  include TiktokCommentsStubs
  include ActiveJob::TestHelper

  around { |example| with_tiktok_comments { example.run } }

  let(:account) { create(:account) }
  let!(:comment_account) { connect_tiktok(account) }
  let(:id) { '7310000000000000001' }
  let(:seen) { [] }

  before { stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, tiktok_video)) }

  after { travel_back }

  def stub_comments(*comments, **)
    stub_tiktok(:get, 'business/comment/list', tiktok_list(:comments, *comments), **)
  end

  def read
    described_class.new(comment_account.reload).call
  end

  def comment
    Inclamo::Comment.known('tiktok', id)
  end

  it 'is due every ten minutes' do
    job = Inclamo::Comments::PollAccountJob
    comment_account.update!(comments_read_at: 7.minutes.ago)
    expect { Inclamo::Comments::PollJob.perform_now }.not_to have_enqueued_job(job)

    comment_account.update!(comments_read_at: 10.minutes.ago)
    expect { Inclamo::Comments::PollJob.perform_now }.to have_enqueued_job(job).with(comment_account.id)
  end

  it 'brings a comment no event told of, and the event that comes afterwards adds nothing' do
    stub_comments(tiktok_comment(id: id))
    read
    expect(comment.thread.conversation.messages.sole.content).to eq('How much is the lamp?')

    deliver_tiktok('insert')

    expect(comment.thread.conversation.messages.count).to eq(1)
    expect(comment_account.reload).to have_attributes(comments_read_at: be_present, read_failures: 0)
  end

  it 'reads the posts of the last 30 days, page after page, and no further' do
    pages = [tiktok_list(:videos, tiktok_video, has_more: true, cursor: 1), tiktok_list(:videos, tiktok_video(id: '7300000000000000002', at: 29.days.ago),
                                                                                         tiktok_video(id: '7300000000000000003', at: 31.days.ago),
                                                                                         has_more: true, cursor: 2),
             tiktok_list(:videos, tiktok_video(id: '7300000000000000004', at: 40.days.ago), has_more: true, cursor: 3)]
    videos = stub_tiktok(:get, 'business/video/list') { pages.shift }
    stub_comments(seen: seen)

    read

    expect(videos).to have_been_requested.times(3)
    expect(seen.map { |request| tiktok_query(request)['video_id'] }).to eq([TiktokCommentsStubs::VIDEO_ID, '7300000000000000002'])
  end

  it 'finds what became hidden, public again and deleted' do
    stub_comments(tiktok_comment(id: id))
    read

    travel 10.minutes
    stub_comments(tiktok_comment(id: id, status: 'HIDDEN'))
    read
    expect(comment).to be_hidden

    travel 10.minutes
    stub_comments(tiktok_comment(id: id))
    read
    expect(comment).not_to be_hidden

    # Missing from two complete readings in a row.
    stub_comments
    2.times do
      travel 10.minutes
      read
    end
    expect(comment).to be_deleted_on_platform
  end

  it 'takes nothing for deleted after a reading that was cut' do
    stub_comments(tiktok_comment(id: id))
    read

    3.times do
      travel 10.minutes
      pages = [tiktok_answer(tiktok_list(:comments, has_more: true, cursor: 30)), tiktok_answer(code: 50_000)]
      stub_request(:get, %r{/business/comment/list/}).to_return(*pages)
      read
    end

    expect(comment).not_to be_deleted_on_platform
    expect(comment_account.reload.read_failures).to eq(3)
  end

  it "waits for TikTok's limits instead of breaking them, and says when they did not suffice" do
    allow(Inclamo::Comments::Tiktok::Quota).to receive(:take).and_raise(Inclamo::Comments::Error::Throttled, 'used up')

    2.times { read }

    expect(Inclamo::Comments::Tiktok::Quota).to have_received(:take).with(
      'business/video/list', account_id: TiktokCommentsStubs::OPEN_ID, until_time: be_within(1.minute).of(8.minutes.from_now), reading: true
    ).twice
    expect(comment_account.reload).to have_attributes(read_error: 'platform_busy')
  end
end
