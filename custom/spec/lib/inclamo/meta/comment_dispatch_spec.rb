# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::CommentDispatch do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let(:setup) { set_up_comments(inbox).tap { |one| send_by_itself(one) } }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }

  around { |example| offering_comments { limited { example.run } } }

  before do
    use_facebook_app
    stub_grants
    connect_ai_agent(account, [])
    stub_write('1001_1/comments')
  end

  after { Current.reset }

  def taken(id, by: MetaCommentStubs::ALICE, post: MetaCommentStubs::POST, **)
    take_comments(setup, remote_comment(id, by: by, **), publication: comment_publication(setup, post))
    stored_comment(setup, id)
  end

  # Another shopper's question, with a reply that waits.
  def another(number, post: MetaCommentStubs::POST, **)
    stub_write("#{post}_#{number}/comments", { id: "#{post}_9#{number}" })
    waiting(taken("#{post}_#{number}", by: ["7#{number}", "Shopper #{number}"], post: post), **)
  end

  def waiting(comment = question, **facts)
    ai_turn(comment, state: 'waiting', text: 'Yes, we do', due_at: Time.current, **facts)
  end

  # Until there is nothing to send now, as the jobs do it.
  def dispatch
    described_class.call(account.id) while described_class.next_at(account.id)&.past?
  end

  # A person's own reply to the comment.
  def replied(comment, state: 'done', at: Time.current)
    comment.actions.create!(kind: 'reply', operation_id: SecureRandom.uuid, text: 'Hello', user: agent, state: state, updated_at: at)
  end

  def every_minute
    Inclamo::Meta::CommentTurnsJob.perform_now
  end

  def at_meta(path)
    /\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{path}")}(?:\?|\z)/
  end

  def stub_write(path, answer = { id: '1001_900' }, status: 200)
    stub_request(:post, at_meta(path)).to_return(status: status, body: answer.to_json)
  end

  def refused_by_meta(code, subcode: nil)
    stub_write('1001_1/comments', meta_error(code, subcode: subcode), status: 400)
  end

  def any_reply
    a_request(:post, %r{\Ahttps://graph\.facebook\.com/v[\d.]+/[^/]+/(?:comments|replies)})
  end

  describe 'a reply that may go' do
    it 'goes once, with the marker, for the AI and nobody else' do
      turn = waiting

      expect(described_class.call(account.id)).to be(true)
      expect(described_class.call(account.id)).to be(false)

      expect(any_reply.with(body: hash_including('message' => 'Yes, we do (AI assistant)'))).to have_been_made.once
      expect(turn.reload).to have_attributes(state: 'sent', problem: nil)
      expect(turn.action).to have_attributes(state: 'done', user: nil, external_id: '1001_900', operation_id: "turn-#{turn.uuid}")
      expect(question.reload.answered_at).to be_present
      expect(thread.reload.owner).to eq('ai')
    end

    it 'has the marker of its language' do
      bind_product(account)
      stub_product(variants: [['42', true]])
      waiting(text: 'Так, маємо', language: 'uk-UA')
      dispatch

      expect(any_reply.with(body: hash_including('message' => 'Так, маємо (ШІ-асистент)'))).to have_been_made
    end

    it 'goes from the decision on by itself' do
      turn = ai_turn(question, state: 'asked', text: nil)
      decision = { category: 'product_question', disposition: 'reply', urgent: false, covers: [question.id], target: question.id,
                   text: 'Yes' }.as_json

      perform_enqueued_jobs { Inclamo::Meta::CommentDecision.new(turn, decision).call }

      expect(turn.reload.state).to eq('sent')
      expect(any_reply).to have_been_made.once
    end

    it 'needs no member in the inbox, and nobody answers for the AI without a turn of its' do
      turn = waiting
      InboxMember.where(inbox_id: inbox.id).delete_all
      actions = Inclamo::Meta::CommentActions.new(question, user: nil, deadline: Inclamo::Meta::Deadline.new(12))

      expect { actions.reply('Yes', 'by-nobody') }.to raise_error(Inclamo::Meta::CommentActions::Refused, 'not_found')
      dispatch

      expect(ending(turn)).to eq(['sent', nil])
      expect(any_reply).to have_been_made.once
    end

    it 'travels in the queue of the comments, never in that of private messages' do
      jobs = [Inclamo::Meta::CommentQuestionJob, Inclamo::Meta::CommentTurnJob, Inclamo::Meta::CommentDispatchJob]

      expect(jobs.map { |job| job.new.queue_name }.uniq).to eq(['low'])
    end
  end

  describe 'without the operator\'s limits' do
    around { |example| limited(nil) { example.run } }

    it 'waits and says why, and goes as soon as there are any' do
      turn = waiting
      dispatch
      every_minute

      expect(turn.reload).to have_attributes(state: 'waiting', problem: 'limits_not_set', due_at: nil)
      expect(any_reply).not_to have_been_made
      expect(described_class.due_accounts).to be_empty

      limited do
        expect(described_class.due_accounts).to eq([account.id])
        perform_enqueued_jobs { every_minute }
      end
      expect(ending(turn)).to eq(['sent', nil])
    end

    it 'says the same with a part of them missing' do
      turn = waiting
      limited(turns_day: nil) { dispatch }

      expect(ending(turn)).to eq(%w[waiting limits_not_set])
    end
  end

  describe 'a used-up limit' do
    it 'keeps the replies of an account apart and in their order' do
      first = waiting
      second = another(2)
      third = another(3)
      dispatch

      expect([first, second, third].map { |turn| ending(turn) }).to eq([['sent', nil], %w[waiting limit_reached], %w[waiting limit_reached]])
      expect(second.reload.due_at).to be_within(2.seconds).of(30.seconds.from_now)

      travel(31.seconds) { dispatch }
      expect([second, third].map { |turn| turn.reload.state }).to eq(%w[sent waiting])
      travel(62.seconds) { dispatch }
      expect(third.reload.state).to eq('sent')
      expect(any_reply).to have_been_made.times(3)
    end

    it 'of one post lets the others go on' do
      limited(post_hour: 1, apart_seconds: 1) do
        waiting
        dispatch
        same = another(2)
        other = another(3, post: '1002')
        travel(2.seconds) { dispatch }

        expect(ending(same)).to eq(%w[waiting limit_reached])
        expect(same.reload.due_at).to be_within(5.seconds).of(1.hour.from_now)
        expect(ending(other)).to eq(['sent', nil])
      end
    end

    it 'comes back for the next one when it is due, once' do
      waiting
      another(2)
      clear_enqueued_jobs

      expect { Inclamo::Meta::CommentDispatchJob.perform_now(account.id) }
        .to have_enqueued_job(Inclamo::Meta::CommentDispatchJob).with(account.id).at(:no_wait)
      expect { 3.times { Inclamo::Meta::CommentDispatchJob.perform_now(account.id) } }
        .to have_enqueued_job(Inclamo::Meta::CommentDispatchJob).with(account.id).at(be_within(2.seconds).of(30.seconds.from_now)).once
    end
  end

  describe 'what is looked at again before sending' do
    def ended(turn = waiting)
      yield
      dispatch
      expect(any_reply).not_to have_been_made
      ending(turn)
    end

    it 'the owner of the thread' do
      expect(ended { Inclamo::Meta::ThreadOwnership.take(thread, agent) }).to eq(%w[cancelled taken_over])
    end

    it 'the comment itself' do
      expect(ended { question.update!(state: 'deleted') }).to eq(%w[cancelled comment_deleted])
    end

    it 'whether somebody has answered' do
      expect(ended { question.update!(answered_at: Time.current) }).to eq(%w[cancelled answered])
    end

    it 'the product of the post' do
      expect(ended { bind_link(account, 'https://example.com/new') }).to eq(%w[stale binding_changed])
    end

    it 'the questions' do
      expect(ended { question.dup.update!(external_id: '1001_2') }).to eq(%w[stale questions_changed])
    end

    it 'the connection of the AI service' do
      expect(ended { Inclamo::AiConnection.active_for(account.id).update!(state: 'disconnected') }).to eq(%w[cancelled ai_disconnected])
    end

    it 'whether comments are still offered to the account' do
      turn = waiting
      offering_comments(accounts: '') { dispatch }

      expect(ending(turn)).to eq(%w[cancelled comments_off])
      expect(any_reply).not_to have_been_made
    end

    it 'whether the AI may still answer comments of the account' do
      turn = waiting
      offering_comments(ai: "#{account.id}0") { dispatch }

      expect(ending(turn)).to eq(%w[cancelled ai_disconnected])
      expect(any_reply).not_to have_been_made
    end

    it 'what the administrator has chosen by now' do
      expect(ended { setup.update!(modes: Inclamo::Meta::Comments.modes('product_question' => 'draft', 'link_request' => 'automatic')) })
        .to eq(['draft', nil])
    end

    it 'the price it names' do
      bind_product(account)
      stub_product
      turn = waiting(text: 'It costs 99 EUR')

      expect(ended(turn) { stub_product(price: '109.0') }).to eq(%w[stale product_changed])
    end

    it 'whether what it says is there has been sold out meanwhile, the product or a size' do
      bind_product(account)
      { 'Yes, it is in stock' => [['42', false], ['43', false]], 'Yes, 42 is available' => [['42', false], ['43', true]],
        'We have it in 42' => [['42', false], ['43', false]] }.each do |text, variants|
        forget_offers
        turn = waiting(text: text)
        expect([text, *ended(turn) { stub_product(variants: variants) }]).to eq([text, 'stale', 'product_changed'])
      end
    end

    it 'nothing of the store when it says nothing of the product' do
      bind_product(account)
      asked = stub_shopify(:product_offer, data: nil, status: 503)
      waiting
      dispatch

      expect(any_reply).to have_been_made.once
      expect(asked).not_to have_been_requested
    end

    it 'whether a person’s reply to the same shopper may be out already, under whichever comment' do
      first = question.dup.tap { |one| one.update!(external_id: '1001_0', answered_at: Time.current) }
      turn = waiting

      expect(ended(turn) { replied(first, state: 'unknown') }).to eq(%w[draft outcome_unknown])
    end

    it 'the access of the source' do
      { permission_missing: -> { stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS) },
        reconnect: -> { stub_grants(answer: { data: { is_valid: false } }) } }.each do |code, lose|
        turn = waiting

        expect(ended(turn, &lose)).to eq(['draft', code.to_s])
        turn.reload.update!(state: 'rejected')
      end
    end

    it 'whether the store has said something the AI has not seen' do
      turn = waiting
      travel(1.minute) do
        setup.comments.create!(external_id: '1001_800', kind: 'store', thread: thread, text: 'Hello', written_at: Time.current)
        expect(ended(turn) { nil }).to eq(%w[draft answered_meanwhile])
      end
    end
  end

  describe 'a take-over at the very moment of sending' do
    it 'stops the reply while Meta has not been asked to publish it' do
      turn = waiting
      stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: hash_including({})).to_return do
        Inclamo::Meta::ThreadOwnership.take(Inclamo::MetaCommentThread.find(thread.id), agent)
        { status: 200, body: token_answer.to_json }
      end

      dispatch

      expect(ending(turn)).to eq(%w[cancelled taken_over])
      expect(any_reply).not_to have_been_made
    end

    it 'does not deny a reply that Meta has already' do
      turn = waiting
      stub_request(:post, at_meta('1001_1/comments')).to_return do
        Inclamo::Meta::ThreadOwnership.take(Inclamo::MetaCommentThread.find(thread.id), agent)
        { status: 200, body: { id: '1001_900' }.to_json }
      end

      dispatch

      expect(ending(turn)).to eq(['sent', nil])
      expect(thread.reload.owner).to eq('person')
    end
  end

  describe 'Meta\'s own limit' do
    before { refused_by_meta(32) }

    it 'keeps the reply and all others of the source waiting, and sends it once it is over' do
      turn = waiting
      other = another(2)
      dispatch

      [turn, other].each { |one| expect(one.reload).to have_attributes(state: 'waiting', problem: 'rate_limited') }
      expect(turn.due_at).to be_within(2.seconds).of(5.minutes.from_now)
      expect(any_reply).to have_been_made.once

      stub_write('1001_1/comments')
      travel(6.minutes) { dispatch }
      expect(ending(turn)).to eq(['sent', nil])
      expect(turn.reload.action).to eq(question.actions.sole)
    end

    it 'holds back what is decided while it lasts as well, and nothing of another source' do
      waiting
      dispatch
      later = Array.new(3) { |index| travel((index + 1) * 30.seconds) { another(index + 2).tap { described_class.call(account.id) } } }

      expect(later.map { |turn| ending(turn) }).to eq([%w[waiting rate_limited]] * 3)
      expect(later.map { |turn| turn.reload.due_at }).to all(be_within(5.seconds).of(5.minutes.from_now))
      expect(any_reply).to have_been_made.once

      instagram = set_up_comments(inbox, network: 'instagram').tap { |one| send_by_itself(one) }
      take_comments(instagram, remote_comment('18001', by: MetaCommentStubs::INSTAGRAM_ALICE))
      stub_write('18001/replies', { id: '18900' })
      elsewhere = waiting(stored_comment(instagram, '18001'))
      travel(2.minutes) { dispatch }
      expect(ending(elsewhere)).to eq(['sent', nil])
    end

    it 'is asked less and less often, but every hour' do
      turn = waiting
      dispatch
      travel(20.minutes) { dispatch }
      expect(turn.reload.due_at).to be_within(5.seconds).of(40.minutes.from_now)
      travel(5.hours) { dispatch }
      expect(turn.reload.due_at).to be_within(5.seconds).of(6.hours.from_now)
    end
  end

  it 'waits when Meta does not say what the access allows' do
    stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: hash_including({})).to_timeout
    turn = waiting
    dispatch

    expect(ending(turn)).to eq(%w[waiting meta_unavailable])
    expect(turn.reload.due_at).to be_within(2.seconds).of(5.minutes.from_now)
  end

  it 'gives a reply that Meta refuses to a person, with the reason' do
    refused_by_meta(100)
    turn = waiting
    dispatch

    expect(ending(turn)).to eq(%w[draft meta_refused])
    expect(turn.reload.due_at).to be_nil
  end

  describe 'an answer of Meta that never comes' do
    before { stub_request(:post, at_meta('1001_1/comments')).to_timeout }

    it 'is never made up for by a second reply' do
      turn = waiting
      dispatch
      expect(ending(turn)).to eq(%w[unknown outcome_unknown])

      travel(1.day) do
        dispatch
        perform_enqueued_jobs { every_minute }
      end

      expect(any_reply).to have_been_made.once
    end

    it 'is settled by the next look at the comments' do
      turn = waiting
      dispatch
      take_comments(setup, remote_comment('1001_901', by: MetaCommentStubs::STORE, text: 'Yes, we do (AI assistant)', parent_id: '1001_1',
                                                      at: Time.current))

      expect(turn.reload.state).to eq('sent')
    end

    it 'is not looked at once more by whoever took the thread over and gave it back since' do
      turn = waiting
      dispatch
      travel(10.seconds) do
        Inclamo::Meta::ThreadOwnership.take(thread, agent)
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
      end
      setup.update!(refreshed_at: 5.minutes.from_now, refresh_problem: nil)
      every_minute

      expect(turn.reload.state).to eq('unknown')
      expect(thread.reload).to have_attributes(owner: 'ai', handoff_reason: nil)
    end

    it 'is a person\'s to look at when the comments were read and it is not there' do
      waiting
      dispatch
      # Read in part, and read by a refresh that may have begun before the reply.
      [[1.minute.from_now, 'unavailable'], [10.seconds.from_now, nil]].each do |time, problem|
        setup.update!(refreshed_at: time, refresh_problem: problem)
        every_minute
        expect(thread.reload.owner).to eq('ai')
      end

      setup.update!(refreshed_at: 1.minute.from_now)
      every_minute
      expect(thread.reload).to have_attributes(owner: 'team', handoff_reason: 'outcome_unknown')
    end
  end

  describe 'a person\'s reply that nobody knows to be out' do
    before { question }

    def read_at(time, problem: nil)
      setup.update!(refreshed_at: time, refresh_problem: problem)
      every_minute
      thread.reload.owner
    end

    it 'gives the thread to the team once the comments were read and it is not there' do
      replied(question, state: 'unknown')

      expect(read_at(10.seconds.from_now)).to eq('ai')
      expect(read_at(1.minute.from_now, problem: 'unavailable')).to eq('ai')
      # Where the AI answers no comments nothing is kept from it.
      expect(offering_comments(ai: '') { read_at(1.minute.from_now) }).to eq('ai')
      expect(read_at(1.minute.from_now)).to eq('team')
      expect(thread.handoff_reason).to eq('outcome_unknown')
    end

    it 'leaves the thread alone when a later one is out, when somebody has looked since, or when nothing waits' do
      replied(question, state: 'unknown', at: 1.minute.ago)
      later = replied(question)
      expect(read_at(1.minute.from_now)).to eq('ai')

      later.destroy!
      travel(10.seconds) do
        Inclamo::Meta::ThreadOwnership.take(thread, agent)
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
      end
      expect(read_at(2.minutes.from_now)).to eq('ai')

      thread.update!(owned_since: nil)
      question.update!(answered_at: Time.current)
      expect(read_at(2.minutes.from_now)).to eq('ai')
      question.update!(answered_at: nil)
      expect(read_at(2.minutes.from_now)).to eq('team')
    end
  end

  describe 'a worker that was cut off' do
    it 'before Meta was asked loses nothing: the reply goes, once' do
      turn = waiting
      allow(Inclamo::Meta::CommentActions).to receive(:new).and_raise(Interrupt)
      expect { described_class.call(account.id) }.to raise_error(Interrupt)
      allow(Inclamo::Meta::CommentActions).to receive(:new).and_call_original
      expect(turn.reload.state).to eq('sending')
      expect(limited { Inclamo::Meta::CommentLimits.current.wait_for(thread) }).to be_present

      every_minute
      expect(turn.reload.state).to eq('sending')

      travel(2.minutes) { perform_enqueued_jobs { every_minute } }
      expect(turn.reload.state).to eq('sent')
      expect(any_reply).to have_been_made.once
    end

    it 'after Meta was asked is not repeated: nobody knows whether it is out' do
      turn = waiting
      stub_request(:post, at_meta('1001_1/comments')).to_raise(Interrupt)
      expect { described_class.call(account.id) }.to raise_error(Interrupt)

      travel(2.minutes) { perform_enqueued_jobs { every_minute } }

      expect(turn.reload.state).to eq('unknown')
      expect(any_reply).to have_been_made.once
    end

    it 'after Meta has answered finds that it is sent' do
      turn = waiting
      allow_any_instance_of(Inclamo::MetaCommentTurn).to receive(:settle).and_raise(Interrupt) # rubocop:disable RSpec/AnyInstance
      expect { described_class.call(account.id) }.to raise_error(Interrupt)
      allow_any_instance_of(Inclamo::MetaCommentTurn).to receive(:settle).and_call_original # rubocop:disable RSpec/AnyInstance

      travel(2.minutes) { perform_enqueued_jobs { every_minute } }

      expect(turn.reload.state).to eq('sent')
      expect(any_reply).to have_been_made.once
    end

    it 'changes nothing when it was slow only and has come to its end meanwhile' do
      turn = waiting(state: 'sending')
      # rubocop:disable RSpec/AnyInstance, Rails/SkipsModelValidations
      allow_any_instance_of(Inclamo::MetaCommentThread).to receive(:with_lock).and_wrap_original do |lock, *args, &block|
        turn.class.where(id: turn.id).update_all(state: 'draft', problem: 'permission_missing', due_at: nil)
        lock.call(*args, &block)
      end
      # rubocop:enable RSpec/AnyInstance, Rails/SkipsModelValidations

      travel(2.minutes) { described_class.pick_up_cut_off }

      expect(ending(turn)).to eq(%w[draft permission_missing])
    end

    it 'leaves a draft that a person was publishing a draft' do
      turn = ai_turn(question, state: 'sending')

      travel(2.minutes) { perform_enqueued_jobs { every_minute } }

      expect(turn.reload.state).to eq('draft')
      expect(any_reply).not_to have_been_made
    end
  end

  describe 'at the same moment' do
    self.use_transactional_tests = false

    after { remove_account(account, agent) }

    def slowly(path, id)
      stub_request(:post, at_meta(path)).to_return do
        sleep 0.3
        { status: 200, body: { id: id }.to_json }
      end
    end

    it 'several workers send one reply once' do
      slowly('1001_1/comments', '1001_900')
      turn = waiting
      id = account.id

      expect(together(*Array.new(4) { -> { described_class.call(id) } }).count(true)).to eq(1)

      expect(any_reply).to have_been_made.once
      expect(turn.reload.state).to eq('sent')
    end

    it 'several workers do not go beyond the limit after it has recovered' do
      turns = [waiting, *(2..4).map { |number| another(number) }]
      %w[1001_1 1001_2 1001_3 1001_4].each { |comment| slowly("#{comment}/comments", comment.sub('_', '_9')) }
      id = account.id

      limited(account_hour: 2, apart_seconds: 1) do
        together(*Array.new(4) { -> { described_class.call(id) } })
        sleep 1.1
        turns.each { |turn| turn.reload.update!(due_at: Time.current) if turn.reload.state == 'waiting' }
        together(*Array.new(4) { -> { described_class.call(id) } })
      end

      expect(any_reply).to have_been_made.twice
      expect(turns.map { |turn| turn.reload.state }).to eq(%w[sent sent waiting waiting])
    end

    it 'the worker waits for whoever is taking the thread over, and sends nothing then' do
      turn = waiting
      theirs = Inclamo::MetaCommentThread.find(thread.id)

      expect(one_held(theirs, :owner, -> { Inclamo::Meta::ThreadOwnership.take(theirs, agent) }, -> { described_class.call(account.id) }))
        .to eq([true, true, false])
      expect(ending(turn)).to eq(%w[cancelled taken_over])
      expect(any_reply).not_to have_been_made
    end

    it 'whoever takes over waits for the worker that is looking at the reply, and finds it on its way or stops it' do
      turn = waiting
      theirs = Inclamo::MetaCommentThread.find(thread.id)

      waited, = one_held(Inclamo::Meta::CommentTurns, :current?, -> { described_class.call(account.id) },
                         -> { Inclamo::Meta::ThreadOwnership.take(theirs, agent) })

      expect(waited).to be(true)
      sent = turn.reload.state == 'sent'
      expect(ending(turn)).to eq(sent ? ['sent', nil] : %w[cancelled taken_over])
      expect(any_reply).to have_been_made.times(sent ? 1 : 0)
    end

    it 'a person who takes over and the worker do not both have their way' do
      turn = waiting
      slowly('1001_1/comments', '1001_900')
      id = account.id
      thread_id = thread.id
      user = agent

      together(-> { described_class.call(id) }, -> { Inclamo::Meta::ThreadOwnership.take(Inclamo::MetaCommentThread.find(thread_id), user) })

      sent = turn.reload.state == 'sent'
      expect(ending(turn)).to eq(sent ? ['sent', nil] : %w[cancelled taken_over])
      expect(any_reply).to have_been_made.times(sent ? 1 : 0)
    end
  end
end
