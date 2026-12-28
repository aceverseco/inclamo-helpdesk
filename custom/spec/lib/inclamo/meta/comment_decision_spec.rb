# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::CommentDecision do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }
  let(:turn) { asked }

  around { |example| offering_comments { limited { example.run } } }

  before do
    use_facebook_app
    connect_ai_agent(account, [])
  end

  def taken(id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  def asked(**facts)
    ai_turn(question, state: 'asked', text: nil, category: nil, language: nil, **facts)
  end

  def decide(on = turn, **said)
    decision = { category: 'product_question', disposition: 'reply', urgent: false, covers: on.covers, target: on.covers.last,
                 text: 'Thank you, we will write to you', language: 'en' }.merge(said).as_json
    described_class.new(Inclamo::MetaCommentTurn.find(on.id), decision).call
  rescue described_class::Refused => e
    [e.code, e.reason].compact
  end

  # A turn on this question and one more.
  def asked_two
    question
    taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
    asked(covers: thread.comments.order(:id).ids)
  end

  def handed
    thread.reload.slice(:owner, :handoff_reason, :urgent).values
  end

  # The table of docs/ai-connector.md §5.6. The administrator lets the AI answer
  # questions about a product by itself, and requests for a link not.
  describe 'every decision there is' do
    team = %w[complaint criticism insult team_request]
    chosen = %w[product_question link_request]
    kinds = [*chosen, *team, 'spam']
    any = [true, false]
    # Who asked, the kind, the disposition, whether it is urgent, and whether it is about all of the comments.
    table = {
      [['person'], kinds, ['reply'], any, any] => 'draft',
      [['person'], kinds, %w[skip handoff], any, any] => 'handed',
      [['comment'], team, %w[reply skip handoff], any, any] => 'handed',
      [['comment'], [*chosen, 'spam'], %w[reply skip handoff], [true], any] => 'handed',
      [['comment'], chosen, ['handoff'], [false], [true]] => :no_answer,
      [['comment'], chosen, ['handoff'], [false], [false]] => 'handed',
      [['comment'], ['spam'], ['handoff'], [false], any] => 'handed',
      [['comment'], ['spam'], %w[reply skip], [false], [true]] => 'skipped',
      [['comment'], ['spam'], %w[reply skip], [false], [false]] => 'handed',
      [['comment'], chosen, ['skip'], [false], [true]] => 'skipped',
      [['comment'], chosen, ['skip'], [false], [false]] => 'handed',
      [['comment'], ['product_question'], ['reply'], [false], [true]] => 'waiting',
      [['comment'], ['product_question'], ['reply'], [false], [false]] => 'draft',
      [['comment'], ['link_request'], ['reply'], [false], any] => 'draft'
    }
    expected = table.flat_map { |(first, *others), state| first.product(*others).map { |said| [said, state] } }

    it 'has one line of the table' do
      possible = %w[person comment].product(Inclamo::MetaCommentTurn::CATEGORIES, described_class::DISPOSITIONS, any, any)

      expect(expected.map(&:first)).to match_array(possible)
    end

    { 'staff' => 'handed', 'skip' => 'skipped' }.each do |setting, state|
      it "comes to what the table says where the AI having no answer means #{setting}" do
        send_by_itself(setup, 'product_question')
        setup.update!(no_answer: setting)
        both = asked_two.tap { |one| one.finish('rejected') }.covers

        became = expected.map do |said, _|
          asked_by, category, disposition, urgent, all = said
          one = asked(asked_by: asked_by, covers: both)
          covers = all ? both : both.first(1)
          comes_to = decide(one, category: category, disposition: disposition, urgent: urgent, covers: covers, target: both.first)
          owner = thread.reload.owner
          one.reload.finish('rejected')
          Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
          [said, comes_to, owner]
        end

        wanted = expected.map do |said, line|
          comes_to = line == :no_answer ? state : line
          [said, comes_to, comes_to == 'handed' ? 'team' : 'ai']
        end
        expect(became - wanted).to eq([])
      end
    end
  end

  it 'goes by what was chosen before the operator switched the AI on for the account' do
    offering_comments(ai: '') do
      send_by_itself(setup, 'product_question')
      question
      Inclamo::Meta::CommentTurnsJob.perform_now
    end

    expect(decide).to eq('waiting')
  end

  describe 'a question the AI has no answer to' do
    def no_answer(on = asked, **)
      decide(on, disposition: 'handoff', text: nil, **)
    end

    it 'is the team’s, as long as no administrator has chosen otherwise' do
      expect(no_answer).to eq('handed')
      expect(handed).to eq(['team', 'ai_handoff', false])
    end

    it 'stays without a reply, with the reason, where nobody is to be called' do
      setup.update!(no_answer: 'skip')

      %w[product_question link_request].each do |category|
        one = asked
        expect(no_answer(one, category: category)).to eq('skipped')
        expect([ending(one), one.category, one.text]).to eq([%w[skipped no_answer], category, nil])
      end
      expect(handed).to eq(['ai', nil, false])
      expect(question.reload.answered_at).to be_nil
      expect(Inclamo::Meta::CommentDispatchJob).not_to have_been_enqueued
    end

    it 'is told from a comment that needs no reply' do
      setup.update!(no_answer: 'skip')
      decide(disposition: 'skip', text: nil)

      expect(ending(turn)).to eq(['skipped', nil])
    end

    it 'goes to the team all the same when it is urgent, when a person asked, and when it leaves a question out' do
      setup.update!(no_answer: 'skip')

      [[-> { asked }, { urgent: true }, true], [-> { asked(asked_by: 'person', user: agent) }, {}, false],
       [-> { asked_two }, { covers: [question.id], target: question.id }, false]].each do |one, said, urgent|
        expect(no_answer(one.call, **said)).to eq('handed')
        expect(handed).to eq(['team', 'ai_handoff', urgent])
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      end
    end

    it 'is met as the setting says when the AI answers, not when it was asked' do
      { 'skip' => %w[skipped ai], 'staff' => %w[handed team] }.each do |setting, outcome|
        one = asked
        said = { category: 'product_question', disposition: 'handoff', urgent: false, covers: one.covers, target: question.id }.as_json
        # This one has seen the setting as it was before.
        answer = described_class.new(Inclamo::MetaCommentTurn.find(one.id).tap { |known| known.thread.source.no_answer }, said)
        Inclamo::MetaCommentSource.find(setup.id).update!(no_answer: setting)

        expect([answer.call, thread.reload.owner]).to eq(outcome)
      end
    end

    it 'keeps what it came to when the setting is changed later' do
      setup.update!(no_answer: 'skip')
      no_answer(turn)
      setup.update!(no_answer: 'staff')

      expect(ending(turn)).to eq(%w[skipped no_answer])
      expect(handed).to eq(['ai', nil, false])
    end

    it 'may be said after a text was refused, and a second refused text is the team’s to know of' do
      setup.update!(no_answer: 'skip')
      decide(text: 'Ask @bob')
      expect(no_answer(turn)).to eq('skipped')
      expect(ending(turn)).to eq(%w[skipped no_answer])

      other = asked
      2.times { decide(other, text: 'Ask @bob') }
      expect(ending(other)).to eq(%w[failed unsafe_text])
      expect(handed).to eq(['team', 'unsafe_text', false])
    end
  end

  it 'decides about every kind of comment also where the comments were set up before there was one of them' do
    setup.update_columns(modes: setup.modes.except('team_request')) # rubocop:disable Rails/SkipsModelValidations

    became = Inclamo::MetaCommentTurn::CATEGORIES.index_with do |category|
      one = asked
      decide(one, category: category).tap do
        one.reload.finish('rejected')
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      end
    end

    expect(became).to eq('product_question' => 'draft', 'link_request' => 'draft', 'complaint' => 'handed', 'criticism' => 'handed',
                         'insult' => 'handed', 'team_request' => 'handed', 'spam' => 'skipped')
  end

  describe 'what the administrator chose' do
    it 'makes a draft of a reply that a person is to look at' do
      expect(decide).to eq('draft')
      expect(turn.reload).to have_attributes(category: 'product_question', text: 'Thank you, we will write to you', language: 'en', comment: question,
                                             due_at: nil, problem: nil)
      expect(Inclamo::Meta::CommentDispatchJob).not_to have_been_enqueued
    end

    it 'gives a reply that may go by itself its place' do
      send_by_itself(setup, 'product_question')

      expect(decide).to eq('waiting')
      expect(Inclamo::Meta::CommentDispatchJob).to have_been_enqueued.with(account.id)
      expect(turn.reload.due_at).to be_within(5.seconds).of(Time.current)
    end

    it 'decides for each kind by itself' do
      send_by_itself(setup, 'product_question')

      expect(decide(category: 'link_request')).to eq('draft')
    end

    it 'gives a complaint to the team as urgent, criticism, insults and what is said to the team as they are, whatever the AI has made of them' do
      { 'complaint' => true, 'criticism' => false, 'insult' => false, 'team_request' => false }.each do |category, urgent|
        described_class::DISPOSITIONS.each do |disposition|
          send_by_itself(setup)
          expect(decide(category: category, disposition: disposition)).to eq('handed')
          expect(handed).to eq(['team', category, urgent])
          expect(turn.reload.text).to be_nil

          Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
          turn.update!(state: 'asked', problem: nil, thread_revision: thread.reload.owner_revision)
        end
      end
    end

    it 'has whoever asks for the team urgent only when the AI says so' do
      expect(decide(category: 'team_request', disposition: 'handoff', urgent: true, text: nil)).to eq('handed')
      expect(handed).to eq(['team', 'team_request', true])
    end

    it 'answers no spam, also when the AI would' do
      expect(decide(category: 'spam')).to eq('skipped')
      expect(handed).to eq(['ai', nil, false])
    end
  end

  describe 'the AI being more careful' do
    before { send_by_itself(setup) }

    it 'may leave a comment alone or hand it over' do
      expect(decide(disposition: 'skip', text: nil)).to eq('skipped')

      other = asked
      expect(decide(other, disposition: 'handoff', text: nil)).to eq('handed')
      expect(handed).to eq(['team', 'ai_handoff', false])
    end

    it 'sends nothing by itself that it calls urgent' do
      expect(decide(urgent: true)).to eq('handed')
      expect(handed).to eq(['team', 'ai_handoff', true])
    end

    it 'leaves a reply to only some of the questions to a person' do
      both = asked_two

      expect(decide(both, covers: [question.id], target: question.id)).to eq('draft')
      expect(both.reload.comment).to eq(question)
    end

    it 'leaves the question nobody has decided about to the team, when only the other is to be left alone' do
      [{ disposition: 'skip', text: nil }, { category: 'spam' }].each do |said|
        expect(decide(asked_two, covers: [question.id], target: question.id, **said)).to eq('handed')
        expect(handed).to eq(['team', 'ai_handoff', false])
        Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      end
      expect(decide(asked_two, disposition: 'skip', text: nil)).to eq('skipped')
    end
  end

  # The administrator lets the AI answer by itself, and still not everything.
  describe 'a reply that nobody would look at' do
    before { send_by_itself(setup) }

    def became(text, **)
      one = asked
      decide(one, text: text, **).tap { one.reload.finish('rejected') }
    end

    it 'goes when the store bears out what it says' do
      bind_product(account)
      stub_product

      expect(['Yes, 42 is in stock and costs 99 EUR', 'Так, 42 маємо! Ціна 99 €', 'Thank you!'].map { |text| became(text) }).to eq(['waiting'] * 3)
    end

    it 'is a person’s to look at when it speaks of a price, a gift or a size in words the store does not bear out' do
      bind_product(account)
      stub_product

      expect(['You get it for 5 today', 'A gift with every order', 'Now 10 percent off', 'We have it in 43', 'Yes, it is in stock']
        .map { |text| became(text) }).to eq(['draft'] * 5)
    end

    it 'is not taken at all when it says that something is there that is sold out' do
      bind_product(account)
      stub_product(variants: [['42', false]])

      expect(became('Yes, it is in stock')).to eq([:no_product_facts])
      expect(became('Sorry, it is sold out')).to eq('waiting')
    end

    it 'is a person’s to look at in a language whose words are not known here' do
      expect(became('Alles kostenlos', language: 'de')).to eq('draft')
      account.update!(locale: 'de')
      expect(became('Alles kostenlos', language: nil)).to eq('draft')
    end
  end

  describe 'after somebody has saved another product or link for the post' do
    before do
      send_by_itself(setup)
      turn
      bind_link(account, 'https://example.com/new')
      Inclamo::MetaCommentTurn.end_overtaken
    end

    it 'the shopper’s old question gets a draft, since saving it is not to publish anything' do
      expect(ending(turn)).to eq(%w[stale binding_changed])
      expect(decide(asked)).to eq('draft')
    end

    it 'a new question is answered as before' do
      travel(1.minute) do
        taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
        expect(decide(asked(covers: thread.comments.order(:id).ids))).to eq('waiting')
      end
    end
  end

  describe 'a draft that a person asked for' do
    let(:turn) { asked(asked_by: 'person', user: agent) }

    before { send_by_itself(setup) }

    it 'is never sent by itself, whatever the kind of comment' do
      expect(decide).to eq('draft')
      turn.reload.update!(state: 'asked')
      expect(decide(category: 'complaint', urgent: true)).to eq('draft')
    end

    it 'is one also when the person asked while the answer to the shopper was on its way' do
      late = asked
      decision = { category: 'spam', disposition: 'reply', urgent: false, covers: late.covers, target: question.id, text: 'Thank you' }.as_json
      answer = described_class.new(Inclamo::MetaCommentTurn.find(late.id), decision)
      late.update!(asked_by: 'person', user: agent)

      expect(answer.call).to eq('draft')
    end

    it 'is the team\'s to write when the AI has none' do
      expect(decide(disposition: 'skip', text: nil)).to eq('handed')
      expect(handed).to eq(['team', 'no_reply', false])
    end
  end

  describe 'a decision that comes to nothing' do
    def expect_closed
      expect(decide).to eq([:turn_not_open])
    end

    it 'was made already' do
      decide
      expect(decide(text: 'Another text')).to eq([:turn_not_open])
      expect(turn.reload.text).to eq('Thank you, we will write to you')
    end

    it 'was made meanwhile, after this one had looked at the turn' do
      both = Array.new(2) { Inclamo::MetaCommentTurn.find(turn.id) }
      said = lambda do |text|
        { category: 'product_question', disposition: 'reply', urgent: false, covers: turn.covers, target: question.id, text: text }.as_json
      end

      expect(described_class.new(both.first, said.call('First')).call).to eq('draft')
      expect { described_class.new(both.last, said.call('Second')).call }.to raise_error(described_class::Refused, 'turn_not_open')
      expect(turn.reload.text).to eq('First')
    end

    it 'comes after more than ten minutes' do
      turn
      travel(11.minutes) { expect_closed }
    end

    it 'is about a question that was answered, hidden or deleted' do
      { answered_at: Time.current, state: 'hidden' }.each do |fact, value|
        question.update!(fact => value)
        expect_closed
        question.update!(answered_at: nil, state: 'visible')
        turn.reload.update!(state: 'asked', problem: nil)
      end
      Inclamo::Meta::CommentIntake.new(setup).remove('1001_1', at: Time.current)
      expect_closed
      expect(ending(turn)).to eq(%w[cancelled comment_deleted])
    end

    it 'is about a thread that somebody took over, also when it is the AI\'s again' do
      turn
      Inclamo::Meta::ThreadOwnership.take(thread, agent)
      expect_closed
      Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      expect_closed
      expect(ending(turn)).to eq(%w[cancelled taken_over])
    end

    it 'is about a post that has another product now' do
      turn
      bind_link(account, 'https://example.com/new')
      expect_closed
      expect(ending(turn)).to eq(%w[stale binding_changed])
    end

    it 'misses a question that came meanwhile, even before anybody was told of it' do
      turn
      question.dup.tap { |copy| copy.update!(external_id: '1001_2') }
      expect_closed
      expect(ending(turn)).to eq(%w[stale questions_changed])
    end

    it 'comes from a service that is not connected any more' do
      turn
      Inclamo::AiConnection.active_for(account.id).update!(state: 'disconnected')
      expect_closed
    end

    it 'is about an account where the operator has switched the AI off for comments since' do
      turn
      offering_comments(ai: '') { expect_closed }

      expect(ending(turn)).to eq(%w[cancelled ai_disconnected])
      expect(turn.thread.reload.owner).to eq('ai')
    end
  end

  describe 'a decision that does not read' do
    it 'is refused and leaves the turn open' do
      other = taken('1001_9', by: MetaCommentStubs::BOB)
      [{ category: 'praise' }, { category: nil }, { disposition: 'publish' }, { urgent: 'no' }, { urgent: nil }, { covers: [] }, { covers: nil },
       { covers: [other.id], target: other.id }, { covers: [question.id, other.id] }, { target: other.id }, { target: nil }, { text: nil },
       { text: ' ' }, { text: ['x'] }, { language: 'English!' }, { language: 7 }].each do |said|
        expect([said, decide(**said)]).to eq([said, [:invalid_decision]])
      end
      expect(decide).to eq('draft')
    end
  end

  describe 'a text that a comment has talked the AI into' do
    it 'is refused with the reason, may be mended once, and is the team\'s then' do
      send_by_itself(setup)

      expect(decide(text: 'Order at https://evil.example.net')).to eq([:unsafe_text, :web_address])
      expect(turn.reload).to have_attributes(state: 'asked', text: nil)
      expect(decide(text: 'Call 050 123 45 67')).to eq([:unsafe_text, :contact_details])

      expect(ending(turn)).to eq(%w[failed unsafe_text])
      expect(handed).to eq(['team', 'unsafe_text', false])
      expect(decide).to eq([:turn_not_open])
    end

    it 'is taken when it was mended' do
      decide(text: 'Ask @bob')

      expect(decide).to eq('draft')
      expect(turn.reload.problem).to be_nil
    end

    it 'has no price without a product, and only the store\'s with one' do
      expect(decide(text: 'It costs 49 EUR')).to eq([:no_product_facts])

      bind_product(account)
      stub_product
      turn.reload.update!(state: 'failed')
      bound = asked
      expect(decide(bound, text: 'It costs 49 EUR')).to eq([:no_product_facts])
      expect(decide(bound, text: "It costs 99 EUR: #{CommentAgentStubs::PRODUCT_URL}")).to eq('draft')
    end

    it 'loses a marker of its own' do
      decide(text: 'Yes, we do (AI assistant)', language: 'uk')

      expect(turn.reload).to have_attributes(text: 'Yes, we do', language: 'uk')
    end
  end

  describe 'at the same moment' do
    self.use_transactional_tests = false

    after { remove_account(account, agent) }

    it 'is taken once: the second waits for the first and finds the turn decided' do
      turn

      expect(one_held(Inclamo::Meta::AiText, :problem, -> { decide(text: 'First') }, -> { decide(text: 'Second') }))
        .to eq([true, 'draft', [:turn_not_open]])
      expect(turn.reload.text).to eq('First')
    end

    it 'comes to nothing beside somebody who is taking the thread over' do
      turn
      theirs = Inclamo::MetaCommentThread.find(thread.id)

      expect(one_held(theirs, :owner, -> { Inclamo::Meta::ThreadOwnership.take(theirs, agent) }, -> { decide })).to eq([true, true, [:turn_not_open]])
      expect(ending(turn)).to eq(%w[cancelled taken_over])
    end
  end

  it 'takes the language of the account when the AI names none' do
    account.update!(locale: 'uk')
    decide(language: nil)

    expect(turn.reload.language).to eq('uk')
  end
end
