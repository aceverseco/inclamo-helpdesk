# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::CommentTurns do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:inbox) { create_page_inbox(account) }
  let(:setup) { set_up_comments(inbox) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }
  let(:connection) { Inclamo::AiConnection.active_for(account.id) }
  let!(:told) { stub_comment_turns }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    resolve_ai_service_publicly
    connect_ai_agent(account, [])
  end

  def taken(id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  def ask(asked_by: 'comment', user: nil)
    described_class.ask(thread.reload, asked_by: asked_by, user: user)
  end

  def reason
    thread.reload.slice(:owner, :handoff_reason).values
  end

  def store_replies(under = '1001_1', at: MetaCommentStubs::WRITTEN_AT + 1.hour)
    take_comments(setup, remote_comment('1001_900', by: MetaCommentStubs::STORE, text: '99', parent_id: under, at: at))
  end

  describe 'a comment that comes in' do
    it 'is asked about once, a moment later, whether the notice or the refresh brought it' do
      2.times { taken('1001_1') }

      soon = be_within(5.seconds).of(described_class::GATHER.from_now)
      expect(Inclamo::Meta::CommentQuestionJob).to have_been_enqueued.with(thread.id).at(soon).once
      expect(Inclamo::Meta::CommentQuestionJob.new.queue_name).to eq('low')
    end

    it 'is asked about together with the next one, which came before the question was put' do
      perform_enqueued_jobs do
        take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', text: 'And in brown?', at: MetaCommentStubs::WRITTEN_AT + 1.second))
      end

      expect(told.sole['comments'].pluck('text')).to eq(['How much?', 'And in brown?'])
      expect(thread.turns.sole).to have_attributes(state: 'asked', comment: stored_comment(setup, '1001_2'), covers: thread.comments.order(:id).ids)
    end

    it 'makes what was prepared without it stale' do
      draft = ai_turn(question)

      expect { taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute) }.to have_enqueued_job(Inclamo::Meta::CommentQuestionJob).with(thread.id)
      expect(ending(draft)).to eq(%w[stale new_question])
    end

    it 'is asked about anew when the shopper has changed it' do
      draft = ai_turn(question)

      taken('1001_1', text: 'How much for two?')

      expect(ending(draft)).to eq(%w[stale new_question])
    end

    it 'is not asked about when it is said to somebody else, answered already, or the thread is not the AI\'s' do
      taken('1001_1')
      Inclamo::Meta::ThreadOwnership.take(thread, agent)
      clear_enqueued_jobs

      taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
      take_comments(setup, remote_comment('1001_3', by: MetaCommentStubs::BOB, parent_id: '1001_1', named: ['5001']))
      take_comments(setup, remote_comment('1001_5', by: MetaCommentStubs::STORE, parent_id: '1001_4', at: MetaCommentStubs::WRITTEN_AT + 1.hour),
                    remote_comment('1001_4', by: %w[5003 Carol]))

      expect(Inclamo::Meta::CommentQuestionJob).not_to have_been_enqueued
    end

    it 'is nobody\'s to ask about without an AI service' do
      connection.update!(state: 'disconnected')

      expect { taken('1001_1') }.not_to have_enqueued_job(Inclamo::Meta::CommentQuestionJob)
    end

    it 'reaches the AI service by no other way than this call' do
      perform_enqueued_jobs { taken('1001_1') }

      expect(a_request(:any, /ai\.example\.com/)).to have_been_made.once
      expect(told.sole.keys).to contain_exactly('contract', 'turn_id', 'asked_by', 'source', 'post', 'comments', 'earlier', 'reply')
    end
  end

  describe '.ask' do
    it 'opens one turn for a notice, the refresh and a person at once' do
      question

      expect(ask).to be_a(Inclamo::MetaCommentTurn)
      expect([ask, ask(asked_by: 'person', user: agent)]).to match([:turn_open, be_a(Inclamo::MetaCommentTurn)])
      expect(thread.turns.count).to eq(1)
    end

    it 'gives a person who asks what the AI is at already, as a draft, without asking it twice' do
      turn = ask(asked_by: 'comment')
      described = -> { turn.reload.slice(:asked_by, :user_id).values }

      expect { ask(asked_by: 'person', user: agent) }.not_to have_enqueued_job(Inclamo::Meta::CommentTurnJob)
      expect(described.call).to eq(['person', agent.id])

      expect(ask(asked_by: 'person', user: create(:user, account: account))).to eq(turn)
      expect(described.call).to eq(['person', agent.id])

      %w[draft waiting sending].each do |state|
        turn.update!(state: state)
        expect(ask(asked_by: 'person', user: agent)).to eq(:turn_open), state
      end
    end

    it 'keeps who asked for a draft' do
      expect(ask(asked_by: 'person', user: agent)).to have_attributes(asked_by: 'person', user: agent, state: 'asked')
    end

    it 'has nothing to ask about an answered, hidden or deleted question' do
      store_replies(question.external_id)

      expect(ask).to eq(:no_question)
    end

    it 'does not ask when the thread is a person\'s, the comments are not offered any more or nobody is connected' do
      Inclamo::Meta::ThreadOwnership.take(thread, agent)
      expect(ask).to eq(:ai_unavailable)

      Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      expect(offering_comments(accounts: '') { ask }).to eq(:ai_unavailable)
      expect(offering_comments(ai: '') { ask }).to eq(:ai_unavailable)

      connection.update!(state: 'disconnected')
      expect(ask).to eq(:ai_unavailable)
    end

    it 'does not ask again by itself while nobody knows whether the last reply is out' do
      ai_turn(question, state: 'unknown')

      expect(ask).to eq(:turn_open)
      expect(ask(asked_by: 'person', user: agent)).to be_a(Inclamo::MetaCommentTurn)
    end

    it 'does not ask by itself either while a person\'s reply to the shopper may be out, whichever comment it is under' do
      reply = question.actions.create!(kind: 'reply', operation_id: 'own', text: 'Hello', user: agent, state: 'unknown', updated_at: 1.minute.ago)
      taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)

      expect(ask).to eq(:turn_open)
      reply.update!(state: 'done')
      expect(ask).to be_a(Inclamo::MetaCommentTurn).and(have_attributes(state: 'asked'))
    end

    it 'asks again once somebody has looked at it and given the thread back' do
      question.actions.create!(kind: 'reply', operation_id: 'own', text: 'Hello', user: agent, state: 'unknown', updated_at: 1.minute.ago)
      Inclamo::Meta::ThreadOwnership.take(thread, agent)
      Inclamo::Meta::ThreadOwnership.return_to_ai(thread)

      expect(ask).to be_a(Inclamo::MetaCommentTurn)
    end

    it 'asks no more than the operator lets it, and without the limits as often as there are questions' do
      ai_turn(question, state: 'failed')

      expect(limited(turns_hour: 1) { ask }).to eq(:ai_unavailable)
      expect(limited(nil) { ask }).to be_a(Inclamo::MetaCommentTurn)
    end
  end

  describe '.put' do
    def put(turn = ask)
      described_class.put(turn)
    end

    it 'gives the turn to the AI service with the bot\'s token' do
      turn = ask
      put(turn)

      expect(told.sole).to include('contract' => 1, 'turn_id' => turn.uuid, 'asked_by' => 'comment')
      expect(a_request(:post, "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/comment-turns")
        .with(headers: { 'Authorization' => "Bearer #{connection.agent_bot.access_token.token}" })).to have_been_made
      expect(turn.reload.state).to eq('asked')
    end

    it 'leaves comments to the team when the AI service does not have the call, and does not ask it again soon' do
      stub_comment_turns(status: 404)

      put

      expect(reason).to eq(%w[team not_supported])
      expect(described_class.unavailable(account.id)).to eq('not_supported')
      other = taken('1001_7', by: MetaCommentStubs::BOB).thread
      expect { described_class.ask_now(other) }.to change { other.reload.handoff_reason }.to('not_supported')
      expect(a_request(:post, /comment-turns/)).to have_been_made.once

      connection.update!(connection_id: 'conn-2')
      expect(described_class.unavailable(account.id)).to be_nil
    end

    it 'leaves the question to the team when it is refused' do
      stub_comment_turns(status: 403)
      turn = ask

      put(turn)

      expect(reason).to eq(%w[team ai_refused])
      expect(ending(turn)).to eq(%w[failed ai_refused])
    end

    it 'puts nothing that was answered or taken over meanwhile' do
      turn = ask
      store_replies

      put(turn)

      expect(ending(turn)).to eq(%w[cancelled answered])
      expect(told).to be_empty
    end

    it 'is tried again twice, and is the team\'s then' do
      stub_comment_turns(status: 503)
      question
      clear_enqueued_jobs

      turn = nil
      perform_enqueued_jobs { turn = ask }

      expect(a_request(:post, /comment-turns/)).to have_been_made.times(3)
      expect(ending(turn)).to eq(%w[failed not_answered])
      expect(reason).to eq(%w[team not_answered])
    end

    it 'is the team\'s also where nobody is to be called for a question without an answer: nobody has looked at it' do
      setup.update!(no_answer: 'skip')
      { 403 => 'ai_refused', 404 => 'not_supported' }.each do |status, problem|
        stub_comment_turns(status: status)
        put
        expect(reason).to eq(['team', problem])
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
      end
    end

    # The AI service may have taken the turn although its answer never came.
    it 'keeps what the AI has decided while its last call was not answered' do
      question
      %w[draft waiting sending skipped].each do |state|
        calls = 0
        stub_request(:post, /comment-turns/).to_return do
          thread.turns.open.sole.update!(state: state, text: 'Thank you!') if (calls += 1) == 3
          { status: 503 }
        end
        clear_enqueued_jobs
        perform_enqueued_jobs { ask }

        turn = thread.turns.order(:id).last
        expect([calls, *ending(turn), *reason]).to eq([3, state, nil, 'ai', nil])
        turn.finish('rejected')
      end
    end
  end

  describe 'every minute' do
    def every_minute
      Inclamo::Meta::CommentTurnsJob.perform_now
    end

    it 'gives a question to the team when the AI service has taken it and says nothing for ten minutes' do
      turn = ask
      travel(9.minutes) { every_minute }
      expect(turn.reload.state).to eq('asked')

      travel(11.minutes) { every_minute }

      expect(ending(turn)).to eq(%w[failed not_answered])
      expect(reason).to eq(%w[team not_answered])
    end

    it 'does so also where nobody is to be called for a question without an answer' do
      setup.update!(no_answer: 'skip')
      ask
      travel(11.minutes) { every_minute }

      expect(reason).to eq(%w[team not_answered])
    end
  end

  describe 'where the operator has the AI off for comments' do
    def switched_off(&)
      offering_comments(ai: "#{account.id}0", &)
    end

    def every_minute
      Inclamo::Meta::CommentTurnsJob.perform_now
    end

    it 'asks nothing, whatever comes in and whoever asks, and says that there is no AI service' do
      switched_off do
        expect(described_class.unavailable(account.id)).to eq('not_connected')
        expect { question }.not_to have_enqueued_job(Inclamo::Meta::CommentQuestionJob)
        described_class.ask_now(thread)
        expect(ask(asked_by: 'person', user: agent)).to eq(:ai_unavailable)
        [1.minute, 2.days].each { |time| travel(time) { perform_enqueued_jobs { every_minute } } }
      end

      expect(thread.turns).to be_empty
      expect(told).to be_empty
      expect(reason).to eq(['ai', nil])
    end

    it 'does not put a question that was on its way' do
      turn = ask
      switched_off { described_class.put(turn) }

      expect(told).to be_empty
      expect(ending(turn)).to eq(%w[cancelled ai_disconnected])
      expect(reason).to eq(['ai', nil])
    end

    it 'ends within a minute what was asked, drafted or waiting, of that account alone' do
      other = create(:account)
      connect_ai_agent(other, [])
      other_setup = set_up_comments(create_page_inbox(other))
      take_comments(other_setup, remote_comment('1001_1'))
      kept = ai_turn(stored_comment(other_setup, '1001_1'))
      turns = %w[asked draft waiting].map.with_index do |state, index|
        ai_turn(taken("1001_1#{index}", by: ["7#{index}", "Shopper #{index}"]), state: state, created_at: 1.hour.ago)
      end

      offering_comments(ai: other.id) { every_minute }

      expect(turns.map { |turn| ending(turn) }.uniq).to eq([%w[cancelled ai_disconnected]])
      expect(turns.map { |turn| turn.thread.reload.owner }.uniq).to eq(['ai'])
      expect(ending(kept)).to eq(['draft', nil])
    end

    it 'has the AI asked about what still waits once it is switched on' do
      switched_off { question }

      expect { travel(1.minute) { every_minute } }.to have_enqueued_job(Inclamo::Meta::CommentQuestionJob).with(thread.id)
    end
  end

  it 'asks again about a question the AI had no answer to only together with the next one' do
    ai_turn(question, state: 'skipped', problem: 'no_answer', text: nil)
    taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)

    described_class.ask_now(thread.reload)

    expect(thread.turns.order(:id).last).to have_attributes(state: 'asked', asked_by: 'comment', covers: thread.comments.order(:id).ids)
  end

  it 'keeps the draft that a person asked for a draft when the shopper adds a question' do
    turn = ask(asked_by: 'person', user: agent)
    taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
    expect(ending(turn)).to eq(%w[stale new_question])

    described_class.ask_now(thread.reload)

    expect(thread.turns.order(:id).last).to have_attributes(state: 'asked', asked_by: 'person', user: agent)
  end

  describe 'at the same moment' do
    self.use_transactional_tests = false

    after { remove_account(account) }

    def ask_together(ids)
      together(*ids.map { |id| -> { described_class.ask(Inclamo::MetaCommentThread.find(id), asked_by: 'comment') } })
    end

    it 'opens one turn however many ask' do
      expect(ask_together([thread.id] * 4).count(:turn_open)).to eq(3)
      expect(Inclamo::MetaCommentTurn.where(thread_id: thread.id).count).to eq(1)
    end

    it 'asks no more than the limit about several shoppers' do
      ids = (1..4).map { |number| taken("1001_#{number}", by: ["7#{number}", "Shopper #{number}"]).thread_id }
      # Time for the others to look before the first has written.
      allow_any_instance_of(Inclamo::Meta::CommentLimits).to receive(:asking_waits_until).and_wrap_original do |asking, *args| # rubocop:disable RSpec/AnyInstance
        asking.call(*args).tap { sleep 0.2 }
      end

      expect(limited(turns_hour: 1) { ask_together(ids) }.count(:ai_unavailable)).to eq(3)
      expect(Inclamo::MetaCommentTurn.where(thread_id: ids).count).to eq(1)
    end
  end
end
