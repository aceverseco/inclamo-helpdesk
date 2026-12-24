# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# Which comments the agent gets, and what stops it for a time
# (docs/behavior/social-comments/agent.md).
RSpec.describe Inclamo::Comments::Agent::Turns, type: :request do
  include_context 'with the AI agent in the comments'

  let(:other) { another_thread }

  def taken(count, at:)
    create_list(:inclamo_comment, count, thread: thread).each { |one| create(:inclamo_comment_turn, comment: one, begun_at: at) }
  end

  def stops
    section(:get, 'agent')['stops']
  end

  it "gives a new comment a turn, and leaves a conversation the team has with the team" do
    expect(turn).to have_attributes(state: 'open', due_at: be_within(5.seconds).of(40.minutes.from_now))

    other.conversation.open!
    comment = comes('How much?', of: other)
    expect(Inclamo::CommentTurn.exists?(comment: comment)).to be(false)
    expect(other.conversation.reload).to be_open
  end

  describe 'the ceilings' do
    it 'give the comment after the hundredth turn of an hour to the team, and say so' do
      ends_at = 30.minutes.from_now
      taken(99, at: 30.minutes.ago)

      comment = comes('How much?', of: other)

      expect(other.conversation.reload).to be_open
      expect(Inclamo::CommentTurn.find_by(comment: comment)).to have_attributes(state: 'passed', result: 'turns_hour')
      expect(stops).to contain_exactly(include('kind' => 'turns_hour', 'comments' => 1, 'liftable' => true))
      expect(Time.zone.parse(stops.first['ends_at'])).to be_within(5.seconds).of(ends_at)
      comes('And another', of: another_thread)
      expect(stops.pluck('comments')).to eq([2])
      expect(section(:get, 'agent')['turns']).to include('kind' => 'turns_hour', 'used' => 100, 'limit' => 100)
    end

    it 'give the comment after the five hundredth turn of a day to the team' do
      stub_const("#{Inclamo::Comments::Agent::Stops}::CEILINGS", [Inclamo::Comments::Agent::Stops::Ceiling.new('turns_day', 1.day, 5)])
      taken(4, at: 20.hours.ago)

      comes('How much?', of: other)

      expect(other.conversation.reload).to be_open
      expect(stops).to contain_exactly(include('kind' => 'turns_day'))
    end

    it 'are a hundred turns an hour and five hundred a day' do
      expect(section(:get, 'agent')['turns'].map { |one| one.values_at('kind', 'limit') }).to eq([['turns_hour', 100], ['turns_day', 500]])
    end

    it 'count anew once an administrator lets the agent go on, and nobody else can' do
      taken(99, at: 30.minutes.ago)
      comes('How much?', of: other)
      id = stops.first['id']
      expect(section(:post, "agent/stops/#{id}/lift")['error']).to eq('forbidden')

      expect(section(:post, "agent/stops/#{id}/lift", user: administrator)['stops']).to be_empty

      thread = another_thread
      comes('Is it in stock?', of: thread)
      expect(thread.conversation.reload).to be_pending
      expect(Inclamo::CommentAgentStop.find(id)).to have_attributes(lifted_by: administrator, lifted_at: be_present)
    end

    it 'open a resolved conversation again without a turn' do
      conversation.resolved!
      taken(99, at: 30.minutes.ago)

      comes('And the shade?')

      expect(conversation.reload).to be_open
    end
  end

  describe 'the pause' do
    # Published public AI replies, a minute apart, the last one at `till`.
    def replies(count, till:)
      Array.new(count) do |n|
        one = create(:inclamo_comment, thread: thread)
        action = create(:inclamo_comment_action, comment: one, kind: 'public_reply', outcome: 'done')
        create(:inclamo_comment_proposal, :published, comment: one, comment_action: action, publish_at: till - (count - n).minutes)
      end
    end

    def suppressed(*proposals)
      proposals.each { |one| Inclamo::Comments::Agent::Stops.suppressed!(one.comment_action) }
    end

    it 'follows a spam block of Meta, for a day, and the store sees it' do
      in_mode('wants_to_buy', 'auto', automatic_replies: true)
      stub_graph(:post, "#{comment.external_id}/comments", graph_error(368, message: 'Temporarily blocked'), status: 400)
      proposes(:reply)
      publish_waiting

      expect(stops).to contain_exactly(include('kind' => 'platform_blocked', 'comment_account' => { 'id' => store.id, 'platform' => 'facebook', 'name' => 'Example Store' }))
      expect(Time.zone.parse(stops.first['ends_at'])).to be_within(5.seconds).of(1.day.from_now)

      # Only what everybody reads is held back.
      next_one = comes('How much?', of: other)
      expect(other.conversation.reload).to be_pending
      2.times { expect(proposes(:reply, comment: next_one, text: 'It costs 49 pounds.')).to eq('outcome' => 'refused', 'reason' => 'paused') }
      expect(finishes(next_one)).to eq('open')
      expect(stops.first['comments']).to eq(1)
      spam = comes('Click my page', of: another_thread)
      stub_hiding(spam)
      expect(proposes(:hide, comment: spam, category: 'spam')).to include('outcome' => 'done')
      expect(finishes(spam)).to eq('resolved')

      travel_to(25.hours.from_now) do
        expect(stops).to be_empty
        later = comes('Is it in stock?', of: another_thread)
        stub_publishing(later)
        expect(proposes(:reply, comment: later, text: 'Yes, it is.')).to include('outcome' => 'done')
      end
    end

    it 'follows three of the last twenty public AI replies that never became public, and counts anew after it' do
      older = replies(2, till: 3.hours.ago)
      last = replies(20, till: Time.current)
      suppressed(*older, *last.first(2), last.first)
      expect(stops).to be_empty

      suppressed(last[5])
      expect(stops).to contain_exactly(include('kind' => 'platform_suppressed'))
      expect(proposes(:reply)).to eq('outcome' => 'refused', 'reason' => 'paused')
      expect(finishes).to eq('open')

      section(:post, "agent/stops/#{stops.first['id']}/lift", user: administrator)
      suppressed(last[6])
      expect(stops).to be_empty
    end

    it 'keeps a reply that waited from going out, and gives its comment to the team' do
      in_mode('wants_to_buy', 'auto', automatic_replies: true)
      proposes(:reply)
      expect(finishes).to eq('resolved')
      Inclamo::Comments::Agent::Stops.blocked!(store)

      publish_waiting

      expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'paused')
      expect(conversation.reload).to be_open
    end
  end

  describe 'a turn nobody finished' do
    let(:job) { Inclamo::Comments::Agent::SettleJob }

    it 'is settled ten minutes after its last action, by the same rule' do
      stub_graph(:post, "#{comment.external_id}/likes", { success: true })
      proposes(:like, category: 'praise')

      travel_to(9.minutes.from_now) { job.perform_now }
      expect(conversation.reload).to be_pending
      travel_to(11.minutes.from_now) { job.perform_now }

      expect(conversation.reload).to be_resolved
      expect(turn).to have_attributes(state: 'finished', result: 'resolved')
    end

    it 'is given to the team when the agent never came' do
      travel_to(39.minutes.from_now) { job.perform_now }
      expect(conversation.reload).to be_pending
      travel_to(41.minutes.from_now) { job.perform_now }

      expect(conversation.reload).to be_open
    end

    it 'ends too when a person has taken the conversation, which stays as it is' do
      conversation.open!
      travel_to(41.minutes.from_now) { job.perform_now }

      expect(conversation.reload).to be_open
      expect(turn).to have_attributes(state: 'finished', result: 'open')
      expect(Inclamo::CommentTurn.waiting).to be_empty
    end

    it 'leaves what a stopped process was doing to the team, and publishes a reply whose job was lost' do
      stub_publishing
      stuck = create(:inclamo_comment_proposal, comment: comment, action: 'private_message', state: 'taken')
      late = create(:inclamo_comment_proposal, comment: comes('How much?', of: other), state: 'taken', publish_at: Time.current)

      travel_to(12.minutes.from_now) { job.perform_now }

      expect(stuck.reload).to be_unknown
      expect(conversation.reload).to be_open
      expect(enqueued_jobs.select { |one| one['job_class'] == 'Inclamo::Comments::Agent::PublishReplyJob' }.pluck('arguments')).to eq([[late.id]])
    end
  end

  describe 'somebody else who answers' do
    it "ends the turn when the store replied in the platform's own app" do
      proposes(:reply)
      remote = Inclamo::Comments::Remote::Comment.new(external_id: '18000000000000777', post_external_id: commented_post.external_id, author_id: store.external_id,
                                                      author_name: 'Example Store', text: 'Yes, 49 pounds', written_at: Time.current, parent_external_id: comment.external_id)
      stub_graph(:get, commented_post.external_id, { id: commented_post.external_id, message: 'Our new desk lamp', is_published: true })

      expect(Inclamo::Comments::Receiving::Receive.new(Inclamo::CommentAccount.find(store.id), remote, source: :webhook).call).to eq(:team_reply)

      expect(conversation.reload).to be_open
      expect(proposals.last).to have_attributes(state: 'withdrawn', reason: 'answered')
      expect(proposes(:hide, category: 'spam')).to eq('error' => 'conversation_not_pending', 'status' => 'open')
    end
  end
end
