# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::UnaskedQuestions do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    connect_ai_agent(account, [])
  end

  def taken(id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  def waiting_shoppers(count)
    Array.new(count) do |index|
      taken("1001_#{index + 1}", by: ["7#{index}", "Shopper #{index}"], at: MetaCommentStubs::WRITTEN_AT + index.minutes).thread
    end
  end

  # The threads the AI is asked about after so long. Redis knows no time but
  # its own, so the marks of the runs before are taken away.
  def asked_after(time, marks: false)
    forget_keys('inclamo:meta:comment-question:*') unless marks
    clear_enqueued_jobs
    travel(time) { described_class.call }
    enqueued_jobs.select { |job| job['job_class'] == 'Inclamo::Meta::CommentQuestionJob' }.map { |job| job['arguments'].sole }
  end

  def team
    thread.reload.slice(:owner, :handoff_reason).values
  end

  it 'finds a question whose job was lost, and none that was put' do
    question
    expect(asked_after(5.seconds)).to be_empty
    expect(asked_after(1.minute)).to eq([thread.id])

    turn = Inclamo::Meta::CommentTurns.ask(thread, asked_by: 'comment')
    %w[asked draft waiting unknown rejected skipped].each do |state|
      turn.update!(state: state)
      expect([state, asked_after(1.minute)]).to eq([state, []])
    end
  end

  it 'finds one whose answer something has overtaken, and has it asked anew' do
    turn = ai_turn(question, state: 'stale')

    Inclamo::Meta::CommentTurns::ANEW.each do |problem|
      turn.update!(problem: problem)
      expect([problem, asked_after(1.minute)]).to eq([problem, [thread.id]])
    end
    %w[unsafe_text ai_refused].each do |problem|
      turn.update!(state: 'failed', problem: problem)
      expect([problem, asked_after(1.minute)]).to eq([problem, []])
    end
  end

  it 'asks anew about a thread that was returned to the AI' do
    ai_turn(question, state: 'rejected')
    expect(asked_after(1.minute)).to be_empty

    Inclamo::Meta::ThreadOwnership.take(thread, agent)
    expect(asked_after(1.minute)).to be_empty
    Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
    expect(asked_after(1.minute)).to eq([thread.id])
  end

  describe 'a reply that has waited for longer than a day' do
    # The operator's limits may keep it that long.
    def overtaken(problem)
      turn = ai_turn(question, state: 'waiting', due_at: 3.days.from_now)
      travel(2.days) { turn.finish('stale', problem) }
    end

    it 'is not lost when the price has changed: the AI is asked anew' do
      overtaken('product_changed')

      expect(asked_after(2.days + 1.minute)).to eq([thread.id])
      expect(asked_after(2.days + 23.hours)).to eq([thread.id])
      expect(team).to eq(['ai', nil])
    end

    it 'is the team\'s, with the reason, when the AI cannot be asked for a day' do
      overtaken('binding_changed')

      expect(asked_after(3.days + 1.minute)).to be_empty
      expect(team).to eq(%w[team binding_changed])
    end
  end

  it 'gives a question that could not be asked for a day to the team, and says so' do
    question

    expect(asked_after(23.hours)).to eq([thread.id])
    expect(team).to eq(['ai', nil])
    expect(asked_after(25.hours)).to be_empty
    expect(team).to eq(%w[team not_asked])
  end

  it 'touches nothing that was here before the AI was connected' do
    question
    travel(3.days) { Inclamo::AiConnection.active_for(account.id).update!(connected_at: Time.current) }

    expect(asked_after(3.days + 1.minute)).to be_empty
    expect(team).to eq(['ai', nil])
  end

  it 'leaves everything where comments are not offered any more or no AI is connected' do
    question
    [1.minute, 2.days].each { |time| expect(offering_comments(accounts: '') { asked_after(time) }).to be_empty }
    Inclamo::AiConnection.active_for(account.id).update!(state: 'disconnected')
    [1.minute, 2.days].each { |time| expect(asked_after(time)).to be_empty }
    expect(team).to eq(['ai', nil])
  end

  describe 'with the operator\'s limits' do
    it 'queues nothing while no more questions may be asked' do
      threads = waiting_shoppers(3)
      ai_turn(threads.first.comments.sole, state: 'stale', problem: 'product_changed')

      expect(limited(turns_hour: 1) { asked_after(1.minute) }).to be_empty
      expect(limited(turns_day: 1) { asked_after(1.minute) }).to be_empty
    end

    it 'queues as many as there are places, those who wait the longest first' do
      threads = waiting_shoppers(4)

      expect(limited(turns_hour: 2) { asked_after(1.minute) }).to eq(threads.first(2).map(&:id))
      expect(asked_after(1.minute)).to eq(threads.map(&:id))
    end

    it 'does not queue again what is in the queue already, and goes on to the next' do
      threads = waiting_shoppers(4)

      expect(limited(turns_hour: 2) { asked_after(1.minute) }).to eq(threads.first(2).map(&:id))
      expect(limited(turns_hour: 2) { asked_after(2.minutes, marks: true) }).to eq(threads.last(2).map(&:id))
      expect(limited(turns_hour: 2) { asked_after(3.minutes, marks: true) }).to be_empty
    end
  end
end
