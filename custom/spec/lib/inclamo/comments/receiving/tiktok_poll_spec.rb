# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/tiktok_comments_stubs')

# The reading of a TikTok account's posts beside its events: every ten minutes,
# the posts of the last 30 days (docs/behavior/social-comments/spec.md).
RSpec.describe 'The readings of a TikTok account' do # rubocop:disable RSpec/DescribeClass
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
    read_tiktok(comment_account)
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

  it 'asks for a missing comment by its id before its text is erased' do
    stub_comments(tiktok_comment(id: id))
    read

    asked = nil
    stub_tiktok(:get, 'business/comment/list') do |request|
      asked = tiktok_query(request)['comment_ids']
      tiktok_list(:comments, *[(tiktok_comment(id: id) if asked)].compact)
    end
    2.times do
      travel 10.minutes
      read
    end
    expect(asked).to eq([id].to_json)
    expect(comment).to have_attributes(state: 'visible', text: be_present, missed_readings: 0)
  end

  it 'leaves a missing comment to a later reading when it may not be asked for now' do
    stub_comments(tiktok_comment(id: id))
    read
    comment.update!(missed_readings: 1)
    client = Inclamo::Comments::TiktokClient
    allow_any_instance_of(client).to receive(:comment).and_raise(Inclamo::Comments::Tiktok::Later.new(wait: 60)) # rubocop:disable RSpec/AnyInstance
    stub_comments
    travel 10.minutes
    read

    expect(comment).to have_attributes(state: 'visible', text: be_present)
    expect(comment_account.reload).to have_attributes(read_failures: 0, comments_read_at: be_within(1.minute).of(Time.current))
  end

  it 'stops when TikTok does not answer three calls in a row' do
    videos = Array.new(5) { |number| tiktok_video(id: "730000000000000010#{number}", at: (number + 1).hours.ago) }
    stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, *videos))
    silent = stub_request(:get, %r{/business/comment/list/}).to_timeout

    read

    expect(silent).to have_been_requested.times(3)
    expect(comment_account.reload).to have_attributes(read_failures: 1, read_error: 'platform_unreachable')
  end

  it 'does not bring back the comment of a contact that was deleted' do
    stub_comments(tiktok_comment(id: id))
    read
    perform_enqueued_jobs(only: [ActiveRecord::DestroyAssociationAsyncJob, DeleteObjectJob]) { comment.thread.contact_inbox.contact.destroy! }

    travel 10.minutes
    read

    expect(comment).to have_attributes(thread_id: nil, text: nil, author_id: nil, author_name: nil)
    expect(account.conversations.count).to eq(0)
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

  it 'keeps the replies under a comment that was hidden, which TikTok no longer lists' do
    reply = tiktok_comment(id: '7310000000000000002', unique_identifier: '+another', parent_comment_id: id, text: 'Good question')
    second = tiktok_comment(id: '7310000000000000003', unique_identifier: '+a-third', parent_comment_id: '7310000000000000002', text: 'Yes')
    stub_comments(tiktok_comment(id: id, replies: 2, reply_list: [reply, second]))
    read

    stub_comments(tiktok_comment(id: id, status: 'HIDDEN'))
    3.times do
      travel 10.minutes
      read
    end

    expect(comment).to be_hidden
    expect(%w[7310000000000000002 7310000000000000003].map { |one| Inclamo::Comment.known('tiktok', one) }).to all(have_attributes(state: 'visible', text: be_present))
  end

  it 'brings back no comment that an event said was deleted while the list still holds it' do
    stub_comments(tiktok_comment(id: id), tiktok_comment(id: '7310000000000000002', unique_identifier: '+another', at: 30.seconds.ago))
    deliver_tiktok('delete', comment_id: '7310000000000000002', at: 10.seconds.ago)
    read
    deliver_tiktok('delete', at: 5.seconds.ago)

    travel 10.minutes
    read

    expect(comment).to have_attributes(deleted_on_platform?: true, text: nil)
    expect(comment.message.content).not_to include('How much')
    expect(Inclamo::Comment.known('tiktok', '7310000000000000002')).to be_nil
  end

  it 'does not take a post that TikTok no longer lists, and refuses to read, for a trouble of the account' do
    gone = create(:inclamo_comment_post, comment_account: comment_account, external_id: '7300000000000000009', active_at: 1.day.ago)
    stub_request(:get, %r{/business/comment/list/}).to_return do |request|
      tiktok_query(request)['video_id'] == gone.external_id ? tiktok_answer(code: 40_002) : tiktok_answer(tiktok_list(:comments, tiktok_comment(id: id)))
    end

    2.times do
      read
      travel 10.minutes
    end

    expect(comment).to be_present
    expect(comment_account.reload).to have_attributes(read_failures: 0, read_error: nil, comments_read_at: be_present)
  end

  it 'comes to every long thread of a post in time, twenty in one reading' do
    stub_const('Inclamo::Comments::Tiktok::PostReading::REPLY_LISTS', 2)
    threads = Array.new(3) { |number| tiktok_comment(id: "731000000000000010#{number}", unique_identifier: "+#{number}", replies: 5) }
    stub_comments(*threads)
    stub_tiktok(:get, 'business/comment/reply/list', tiktok_list(:comments), seen: seen)

    read
    expect(seen.size).to eq(2)

    20.times do
      travel 10.minutes
      read
    end
    expect(seen.map { |request| tiktok_query(request)['comment_id'] }.uniq).to match_array(threads.pluck(:comment_id))
  end

  # A reading that slept until TikTok takes calls again would hold one of the few
  # threads that also send the messages of every account.
  describe "with TikTok's limits used up" do
    let(:job) { Inclamo::Comments::PollAccountJob }
    let(:quota) { Inclamo::Comments::Tiktok::Quota }
    let(:slept) { [] }

    before do
      allow(quota).to receive(:sleep) do |seconds|
        slept << seconds
        # Whole seconds alone would leave a wait of a fraction where it was.
        travel(seconds, with_usec: true)
      end
    end

    def waiting
      enqueued_jobs.select { |one| one['job_class'] == job.name }
    end

    # The minutes until then pass, and the reading goes on.
    def go_on
      travel_to(Time.zone.at(waiting.sole[:at]))
      perform_enqueued_jobs(only: job)
    end

    it 'gives its thread back and goes on by itself once an endpoint is free again' do
      stub_comments(tiktok_comment(id: id))
      quota.pause!('business/comment/list')

      read

      expect(slept.sum).to be <= 2
      expect(waiting.sole[:at]).to be_within(10).of(5.minutes.from_now.to_f)
      expect(comment_account.reload).to have_attributes(read_failures: 0, comments_read_at: nil)

      # The pause of TikTok's limit is over.
      forget_quota
      go_on
      expect(comment).to be_present
      expect(waiting).to be_empty
      expect(comment_account.reload.comments_read_at).to be_present
    end

    it 'goes on within a long post where it stopped, and knows at the end what is missing from the whole of it' do
      stub_const("#{quota}::PER_ACCOUNT", 5) # four for a reading
      post = create(:inclamo_comment_post, comment_account: comment_account, external_id: TiktokCommentsStubs::VIDEO_ID)
      gone = create(:inclamo_comment, :counted_only, post: post, external_id: '7310000000000000999', first_read_at: 1.hour.ago)
      ids = Array.new(6) { |number| "731000000000000010#{number}" }
      stub_tiktok(:get, 'business/comment/list', seen: seen) do |request|
        page = tiktok_query(request)['cursor'].to_i
        tiktok_list(:comments, tiktok_comment(id: ids[page], unique_identifier: "+#{page}"), has_more: page < 5, cursor: page + 1)
      end

      read
      expect(Inclamo::Comment.where(external_id: ids).count).to eq(4)
      # The next one the schedule starts meanwhile leaves it to this one.
      expect { read }.not_to(change(seen, :size))
      go_on

      expect(seen.map { |request| tiktok_query(request)['cursor'].to_i }).to eq((0..5).to_a)
      expect(Inclamo::Comment.where(external_id: ids).count).to eq(6)
      expect(gone.reload.missed_readings).to eq(1)

      travel 10.minutes
      read
      go_on
      expect(gone.reload).to be_deleted_on_platform
      expect(Inclamo::Comment.where(external_id: ids)).to all(have_attributes(state: 'visible', missed_readings: 0))
      expect(slept.sum).to be <= 4
    end

    it 'reads the other posts of the account when it goes on, each once' do
      stub_const("#{quota}::PER_ACCOUNT", 3) # two for a reading
      videos = Array.new(5) { |number| tiktok_video(id: "730000000000000010#{number}", at: (number + 1).hours.ago) }
      stub_tiktok(:get, 'business/video/list', tiktok_list(:videos, *videos))
      stub_comments(seen: seen)

      read
      2.times { go_on }

      expect(seen.map { |request| tiktok_query(request)['video_id'] }).to eq(videos.pluck(:item_id))
      expect(waiting).to be_empty
      expect(comment_account.reload.read_failures).to eq(0)
    end

    it 'gives up after eight minutes and says that TikTok takes no more requests' do
      started = Time.current
      allow(quota).to receive(:count).and_return(60_000)

      read
      go_on while waiting.any?

      expect(Time.current).to be_between(started + 6.minutes, started + 8.minutes)
      expect(comment_account.reload).to have_attributes(read_failures: 1, read_error: 'platform_busy')
      # The next reading starts anew.
      expect { read }.to(change { waiting.size })
    end

    it 'leaves what it kept to nobody else, and reads no more once the account is switched off' do
      stub_comments(seen: seen)
      quota.pause!('business/comment/list')
      read
      forget_quota
      comment_account.update!(enabled: false)
      go_on
      expect(seen).to be_empty

      comment_account.update!(enabled: true)
      read
      expect(seen.size).to eq(1)
    end
  end
end
