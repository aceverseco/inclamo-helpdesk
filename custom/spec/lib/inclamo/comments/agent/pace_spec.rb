# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# How often the AI agent may speak (docs/behavior/social-comments/agent.md, "The
# agent keeps a pace"). Two turns at the same moment: at_once_spec.rb.
RSpec.describe Inclamo::Comments::Agent::Pace, type: :request do
  include_context 'with the AI agent in the comments'

  before { in_mode('wants_to_buy', 'auto', automatic_replies: true) }

  def published_before(count, post: commented_post, at: 30.minutes.ago)
    Array.new(count) { create(:inclamo_comment_proposal, :published, comment: create(:inclamo_comment, thread: another_thread(post: post)), publish_at: at) }
  end

  def refused(comment = self.comment)
    proposes(:reply, comment: comment).values_at('outcome', 'reason')
  end

  it 'leaves the twenty-first reply under a post within an hour to the team, and says so' do
    ends_at = 30.minutes.from_now
    published_before(20)

    expect(refused).to eq(%w[refused limit])
    expect(finishes).to eq('open')
    stop = section(:get, 'agent')['stops'].first
    expect(stop).to include('kind' => 'replies_post', 'comments' => 1, 'liftable' => false, 'post' => { 'id' => commented_post.id, 'caption' => 'Our new desk lamp' })
    expect(Time.zone.parse(stop['ends_at'])).to be_within(5.seconds).of(ends_at)
    expect(section(:post, "agent/stops/#{stop['id']}/lift", user: administrator)['error']).to eq('stop_ends_by_itself')

    elsewhere = comes('How much?', of: another_thread(post: create(:inclamo_comment_post, comment_account: store)))
    expect(proposes(:reply, comment: elsewhere)).to include('outcome' => 'done')
    travel_to(31.minutes.from_now) { expect(proposes(:reply, comment: comes('Price?', of: another_thread), text: 'It costs 49 pounds.')).to include('outcome' => 'done') }
  end

  it 'leaves the sixty-first reply of a Meta account within an hour to the team' do
    4.times { published_before(15, post: create(:inclamo_comment_post, comment_account: store)) }

    expect(refused).to eq(%w[refused limit])
    expect(section(:get, 'agent')['stops'].pluck('kind')).to eq(['replies_account'])
  end

  it 'holds an account of TikTok to thirty replies an hour' do
    29.times.each_slice(15) { |some| published_before(some.size, post: create(:inclamo_comment_post, comment_account: store)) }
    last = published_before(1, post: create(:inclamo_comment_post, comment_account: store)).first
    store.update_columns(platform: 'tiktok')
    pace = described_class.new(Inclamo::Comment.find(comment.id))

    expect { pace.reply!('It is 49 pounds.', by_itself: true) }.to raise_error(Inclamo::Comments::Agent::Refused) { |refused| expect(refused.limit[:kind]).to eq('replies_account') }
    last.update!(publish_at: 61.minutes.ago)
    expect { pace.reply!('It is 49 pounds.', by_itself: true) }.not_to raise_error
  end

  it 'publishes one reply per comment and two per thread, of the agent or a draft a person sent' do
    2.times { |n| create(:inclamo_comment_proposal, :published, comment: create(:inclamo_comment, thread: thread, written_at: (n + 2).hours.ago), decided_by: agent, decided_at: Time.current) }
    expect(refused).to eq(%w[refused limit])

    answered = comes('How much?', of: another_thread)
    answered.update!(reply_external_id: '18000000000000555')
    expect(refused(answered)).to eq(%w[refused already_sent])
  end

  it 'publishes two replies of an account twenty seconds apart, the second one waiting' do
    other = comes('How much?', of: another_thread)
    freeze_time do
      expect(proposes(:reply)).to include('outcome' => 'done')
      expect(proposes(:reply, comment: other, text: 'It costs 49 pounds.')).to include('outcome' => 'done')
      expect(proposals.pluck(:publish_at)).to eq([Time.current, 20.seconds.from_now])
      expect(enqueued_jobs.select { |job| job['job_class'].end_with?('PublishReplyJob') }.map { |job| Time.zone.at(job[:at]) }).to eq([Time.current, 20.seconds.from_now])
    end
  end

  it 'writes privately to a person once a day, whatever post they comment on' do
    stub_private_messages
    expect(proposes(:private_message)).to include('outcome' => 'done')

    elsewhere = create(:inclamo_comment_thread, commented_post: create(:inclamo_comment_post, comment_account: store), commenter_id: commenter_id)
    second = comes('And this one?', of: elsewhere)
    expect(proposes(:private_message, comment: second)).to eq('outcome' => 'refused', 'reason' => 'limit')
    expect(finishes(second)).to eq('open')

    travel_to(25.hours.from_now) { expect(proposes(:private_message, comment: comes('And now?', of: elsewhere.reload))).to include('error' => 'conversation_not_pending') }
    elsewhere.conversation.reload.resolved!
    travel_to(25.hours.from_now) { expect(proposes(:private_message, comment: comes('And now?', of: elsewhere.reload))).to include('outcome' => 'done') }
  end
end
