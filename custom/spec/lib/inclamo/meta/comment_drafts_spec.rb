# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/meta_turn_stubs')

RSpec.describe Inclamo::Meta::CommentDrafts do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:colleague) { create(:user, account: account, role: :agent) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent, colleague]) }
  let(:setup) { set_up_comments(inbox) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }
  let(:turn) { ai_turn(question) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
    connect_ai_agent(account, [])
    stub_write('1001_1/comments')
  end

  after { Current.reset }

  def taken(id, in_setup: setup, **)
    take_comments(in_setup, remote_comment(id, **))
    stored_comment(in_setup, id)
  end

  # The code of the refusal, or nil when there was none.
  def refusal
    Current.account = account
    yield
    nil
  rescue Inclamo::Meta::CommentActions::Refused => e
    e.code
  end

  def approve(text = 'Yes, 99 EUR', operation = 'first', draft: turn, user: agent)
    refusal { drafts(draft, user).approve(text, operation) }
  end

  def reject(draft = turn, user: agent)
    refusal { drafts(draft, user).reject }
  end

  # Each request reads the turn anew.
  def drafts(draft, user)
    described_class.new(Inclamo::MetaCommentTurn.find(draft.id), user: user, deadline: Inclamo::Meta::Deadline.new(12))
  end

  def answer(text = 'It is 99', operation = 'own', comment: question, user: colleague)
    refusal { Inclamo::Meta::CommentActions.new(comment, user: user, deadline: Inclamo::Meta::Deadline.new(12)).reply(text, operation) }
  end

  def at_meta(path)
    /\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{path}")}(?:\?|\z)/
  end

  def stub_write(path, answer = { id: '1001_900' }, status: 200)
    stub_request(:post, at_meta(path)).to_return(status: status, body: answer.to_json)
  end

  def published(path = '1001_1/comments', **params)
    a_request(:post, at_meta(path)).with(body: hash_including(params.stringify_keys))
  end

  def nothing_published
    expect(a_request(:any, /graph\.facebook\.com/).with { |request| request.method != :get }).not_to have_been_made
  end

  def bind(url, revision: 0)
    place = Inclamo::Meta::PublicationRef::Place.new(network: 'facebook', source_id: MetaStubs::PAGE_ID, publication_id: "#{MetaStubs::PAGE_ID}_1001")
    Inclamo::Meta::BindingEditor.new(account_id: account.id, place: place, user: colleague).write!(revision: revision, choice: { url: url })
  end

  describe 'an approval' do
    it 'publishes the draft with the marker, as the person, and leaves the thread with the AI' do
      expect(approve).to be_nil

      expect(published(message: 'Yes, 99 EUR (AI assistant)')).to have_been_made.once
      expect(turn.reload).to have_attributes(state: 'sent', edited: false, problem: nil,
                                             action: have_attributes(user: agent, state: 'done', operation_id: 'first', external_id: '1001_900'))
      expect(question.reload.answered_at).to be_present
      expect(thread.reload).to have_attributes(owner: 'ai', assignee: nil, owner_revision: 0)
    end

    it 'takes the words of the person, and the marker stays at their end in the language of the draft' do
      turn.update!(language: 'uk')

      expect(approve(" Так, є за 99 EUR: https://other.example.com/boots (AI assistant)\n")).to be_nil

      expect(published(message: 'Так, є за 99 EUR: https://other.example.com/boots (ШІ-асистент)')).to have_been_made.once
      expect(turn.reload).to have_attributes(state: 'sent', edited: true, text: 'Так, є за 99 EUR: https://other.example.com/boots')
    end

    it 'has to do for everyone who reads it, with the marker and the name in front counted in' do
      room = 8000 - ' (AI assistant)'.length
      texts = { ' (AI assistant) ' => :text_empty, nil => :text_empty, "\u0000" => :text_empty, 'a' * (room + 1) => :text_too_long,
                'Write to help@example.com' => :text_contact_details, 'Order #1004 is on its way' => :text_order }

      expect(texts.keys.index_with { |text| approve(text) }).to eq(texts)
      nothing_published
      expect(turn.reload).to have_attributes(state: 'draft', text: 'Yes, 99 EUR', problem: nil)
      expect(approve('a' * room)).to be_nil
    end

    it 'stands beside a reply on Instagram, beginning with the name and ending with the marker' do
      instagram = set_up_comments(inbox, network: 'instagram')
      taken('18001', in_setup: instagram, by: MetaCommentStubs::INSTAGRAM_BOB)
      nested = taken('18002', in_setup: instagram, by: MetaCommentStubs::INSTAGRAM_ALICE, parent_id: '18001',
                              parent_author_id: MetaStubs::INSTAGRAM_ID)
      stub_write('18001/replies', { id: '18900' })

      expect(approve(draft: ai_turn(nested))).to be_nil
      expect(published('18001/replies', message: '@alice.a Yes, 99 EUR (AI assistant)')).to have_been_made.once
    end

    it 'comes to the same however often it arrives, from whomever' do
      expect([approve, approve, approve('Another one', 'second', user: colleague)]).to eq([nil, nil, nil])

      expect(published).to have_been_made.once
      expect(turn.reload).to have_attributes(text: 'Yes, 99 EUR', action: have_attributes(user: agent))
    end

    it 'is of a member of the inbox only' do
      expect(approve(user: create(:user, account: account, role: :agent))).to eq(:not_found)

      nothing_published
      expect(ending(turn)).to eq(['draft', nil])
    end
  end

  describe 'what has happened since the draft was made' do
    # Whatever it is, the turn ends with it, and an approval sends nothing any
    # more. `sweep`: whether the turn was ended by the event itself.
    def ends_with(state, problem, code)
      expect(ending(turn)).to eq([state, problem])
      expect(approve).to eq(code)
      nothing_published
      # A write that nobody has told the turns of is noticed at the approval.
      turn.update!(state: 'draft', problem: nil)
      expect(approve).to eq(code)
      expect(ending(turn)).to eq([state, problem])
      nothing_published
    end

    before { turn }

    it 'is another question of the shopper, which the AI has not seen' do
      taken('1001_7', text: 'And in brown?', at: MetaCommentStubs::WRITTEN_AT + 1.minute)

      expect(ending(turn)).to eq(%w[stale new_question])
      expect(approve).to eq(:turn_not_open)
      nothing_published
    end

    it 'is another product or link of the post, also when the choice is cleared or was the first one' do
      bind('https://shop.example.com/boots')
      ends_with('stale', 'binding_changed', :binding_changed)

      later = ai_turn(question)
      bind('https://shop.example.com/boots', revision: 1)
      expect(ending(later)).to eq(['draft', nil])
      bind(nil, revision: 1)
      expect(ending(later)).to eq(%w[stale binding_changed])
    end

    it 'is the comment deleted, or hidden from here or at Meta' do
      Inclamo::Meta::CommentIntake.new(setup).remove('1001_1', at: Time.current)
      ends_with('cancelled', 'comment_deleted', :comment_deleted)
    end

    it 'is the comment hidden here' do
      stub_write('1001_1', { success: true })
      refusal { Inclamo::Meta::CommentActions.new(question, user: colleague, deadline: Inclamo::Meta::Deadline.new(12)).hide }

      expect(ending(turn)).to eq(%w[cancelled comment_hidden])
      expect(approve).to eq(:comment_hidden)
    end

    it 'is the comment hidden at Meta' do
      taken('1001_1', hidden: true)
      ends_with('cancelled', 'comment_hidden', :comment_hidden)
    end

    it 'is an answer the store gave in Meta’s own applications' do
      take_comments(setup, remote_comment('1001_2', by: MetaCommentStubs::STORE, text: 'It is 99', at: MetaCommentStubs::WRITTEN_AT + 1.minute,
                                                    parent_id: '1001_1', parent_author_id: MetaCommentStubs::ALICE.first))
      ends_with('cancelled', 'answered', :answered_meanwhile)
    end

    it 'is the thread taken over, also once it is back with the AI' do
      Inclamo::Meta::ThreadOwnership.take(thread, colleague)
      ends_with('cancelled', 'taken_over', :taken_over)

      Inclamo::Meta::ThreadOwnership.return_to_ai(thread)
      ends_with('cancelled', 'taken_over', :taken_over)
    end

    it 'is the AI service disconnected' do
      stub_ai_removal
      resolve_ai_service_publicly
      Inclamo::Ai::Disconnect.call(account: account)

      ends_with('cancelled', 'ai_disconnected', :ai_unavailable)
    end

    it 'is the AI switched off for the comments of the account' do
      offering_comments(ai: '') do
        Inclamo::Meta::CommentTurns.end_without_ai
        ends_with('cancelled', 'ai_disconnected', :ai_unavailable)
      end
    end

    it 'leaves other threads and other posts alone' do
      bobs = ai_turn(taken('1001_5', by: MetaCommentStubs::BOB))
      take_comments(setup, remote_comment('1002_1'), publication: comment_publication(setup, '1002'))
      elsewhere = ai_turn(stored_comment(setup, '1002_1'))

      Inclamo::Meta::CommentIntake.new(setup).remove('1001_1', at: Time.current)
      expect([bobs, elsewhere].map { |one| ending(one) }).to eq([['draft', nil]] * 2)

      bind('https://shop.example.com/boots')
      expect([bobs, elsewhere].map { |one| one.reload.state }).to eq(%w[stale draft])
    end
  end

  describe "a person's own reply" do
    before { turn }

    it 'ends the draft as answered, without the marker and with the thread still the AI’s' do
      expect(answer).to be_nil

      expect(published(message: 'It is 99')).to have_been_made.once
      expect(ending(turn)).to eq(%w[cancelled answered])
      expect(approve).to eq(:answered_meanwhile)
      expect(published).to have_been_made.once
      expect(thread.reload).to have_attributes(owner: 'ai', owner_revision: 0)
    end

    it 'takes a waiting reply out of the queue as well' do
      turn.update!(state: 'waiting', problem: 'limits_not_set', due_at: 1.hour.from_now)
      answer

      expect(turn.reload).to have_attributes(state: 'cancelled', problem: 'answered', due_at: nil)
    end

    it 'that nobody knows the end of holds the draft back, also under another comment of the shopper' do
      later = taken('1001_7', text: 'And in brown?', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
      later.actions.create!(operation_id: 'own', kind: 'reply', text: 'Yes, 99', user: colleague, state: 'unknown')
      draft = ai_turn(question)

      expect(approve(draft: draft)).to eq(:outcome_unknown)
      expect(ending(draft)).to eq(%w[draft outcome_unknown])
      nothing_published
    end

    # Meta has not told the helpdesk of a reply the store gave in Meta's own
    # applications while it was asked what the access allows.
    it 'that comes in while the draft is on its way holds it back' do
      stub_request(:get, "#{MetaStubs::GRAPH}/debug_token").with(query: hash_including({})).to_return do
        setup.comments.create!(external_id: '1001_800', kind: 'store', thread: thread, text: 'It is 99', written_at: Time.current)
        { status: 200, body: token_answer.to_json }
      end

      expect(approve).to eq(:answered_meanwhile)
      expect(ending(turn)).to eq(%w[draft answered_meanwhile])
      nothing_published
    end

    it 'leaves the draft where it is when Meta refuses it' do
      stub_write('1001_1/comments', meta_error(4), status: 400)

      expect(answer).to eq(:rate_limited)
      expect(ending(turn)).to eq(['draft', nil])
    end

    it 'on its way to another comment of the thread holds the draft back, as the draft holds it' do
      later = taken('1001_7', text: 'And in brown?', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
      on_its_way = later.actions.create!(operation_id: 'own', kind: 'reply', text: 'Yes', user: colleague, state: 'sending')
      draft = ai_turn(question)

      expect(approve(draft: draft)).to eq(:already_sending)
      expect(ending(draft)).to eq(['draft', nil])

      on_its_way.destroy!
      question.actions.create!(operation_id: 'ai', kind: 'reply', text: 'Yes', state: 'sending')
      expect(answer(comment: later)).to eq(:already_sending)
      nothing_published
    end
  end

  describe 'what Meta makes of it' do
    it 'leaves a refused draft open, in the words of the person, with what stood in the way' do
      stub_write('1001_1/comments', meta_error(200), status: 400)

      expect(approve('No, sold out')).to eq(:permission_missing)
      expect(turn.reload).to have_attributes(state: 'draft', text: 'No, sold out', edited: true, problem: 'permission_missing')

      stub_write('1001_1/comments')
      expect(approve('No, sold out')).to be_nil
      expect(turn.reload).to have_attributes(state: 'sent', problem: nil)
    end

    it 'ends the draft with a comment that turns out to be deleted' do
      stub_write('1001_1/comments', meta_error(100, subcode: 33), status: 400)
      stub_gone('1001_1')

      expect(approve).to eq(:comment_deleted)
      expect(ending(turn)).to eq(%w[cancelled comment_deleted])
    end

    it 'ends a refused draft for good when the thread was taken over meanwhile' do
      turn
      stub_request(:post, at_meta('1001_1/comments')).to_return do
        Inclamo::Meta::ThreadOwnership.take(thread, colleague)
        expect(turn.reload.state).to eq('sending')
        { status: 400, body: meta_error(4).to_json }
      end

      expect(approve).to eq(:rate_limited)
      expect(ending(turn)).to eq(%w[cancelled taken_over])
    end

    it 'never repeats a reply Meta did not answer about, and the next look at the comments settles it' do
      stub_request(:post, at_meta('1001_1/comments')).to_timeout

      expect([approve, approve, approve('Yes, 99 EUR', 'second', user: colleague)]).to eq([:outcome_unknown] * 3)
      expect(published).to have_been_made.once
      expect(turn.reload).to have_attributes(state: 'unknown', action: have_attributes(state: 'unknown'))

      take_comments(setup, remote_comment('1001_900', by: MetaCommentStubs::STORE, text: 'Yes, 99 EUR (AI assistant)', at: Time.current,
                                                      parent_id: '1001_1', parent_author_id: MetaCommentStubs::ALICE.first))
      expect(turn.reload).to have_attributes(state: 'sent', action: have_attributes(state: 'done', external_id: '1001_900'))
    end

    it 'is looked up when whoever sent it was cut off' do
      cut_off = lambda do |state|
        action = question.actions.create!(operation_id: state, kind: 'reply', text: 'Yes', state: state) unless state == 'none'
        turn.update!(state: 'sending', action: action)
        travel_to(2.minutes.from_now) { Inclamo::MetaCommentTurn.settle_cut_off }
        turn.reload.state
      end

      expect(%w[none refused sending unknown done].index_with(&cut_off))
        .to eq('none' => 'draft', 'refused' => 'draft', 'sending' => 'unknown', 'unknown' => 'unknown', 'done' => 'sent')
      turn.update!(state: 'sending', action: nil)
      Inclamo::MetaCommentTurn.settle_cut_off
      expect(turn.reload.state).to eq('sending')
    end
  end

  describe 'a rejection' do
    it 'ends a draft and a waiting reply, answers nobody and leaves the thread with the AI' do
      expect([reject, reject(user: colleague)]).to eq([nil, nil])
      expect(ending(turn)).to eq(['rejected', nil])
      expect(approve).to eq(:turn_not_open)

      waiting = ai_turn(question, state: 'waiting')
      reject(waiting)
      expect(ending(waiting)).to eq(['rejected', nil])

      nothing_published
      expect(question.reload.answered_at).to be_nil
      expect(thread.reload).to have_attributes(owner: 'ai', owner_revision: 0)
    end

    it 'comes too late for what is published, or on its way, and says why there is nothing left to reject' do
      ends = { 'sent' => nil, 'sending' => nil, 'unknown' => nil, 'stale' => 'binding_changed', 'cancelled' => 'taken_over' }.map do |state, problem|
        reject(ai_turn(question, state: state, problem: problem)).tap { thread.turns.update_all(state: 'failed') } # rubocop:disable Rails/SkipsModelValidations
      end

      expect(ends).to eq([:turn_not_open, :turn_not_open, :outcome_unknown, :binding_changed, :taken_over])
    end
  end

  # Two people at once, each with a database connection of their own, so this
  # runs outside the examples' transaction and removes what it made.
  describe 'at the same moment' do
    self.use_transactional_tests = false

    after { remove_account(account, agent, colleague) }

    def slowly(answer, status: 200)
      stub_request(:post, at_meta('1001_1/comments')).to_return do
        sleep 0.6
        { status: status, body: answer.to_json }
      end
    end

    it 'publishes one of two approvals, and tells both that it is out' do
      slowly({ id: '1001_900' })
      turn

      expect(together(-> { approve('Yes, 99 EUR', 'first') }, -> { approve('No, sold out', 'second', user: colleague) })).to eq([nil, nil])

      expect(published).to have_been_made.once
      expect(question.actions.sole).to have_attributes(state: 'done')
      expect(turn.reload.state).to eq('sent')
    end

    it 'gives the refusal of the first to the second, without asking Meta again' do
      slowly(meta_error(4), status: 400)
      turn

      expect(together(-> { approve }, -> { approve('Yes', 'second', user: colleague) })).to eq([:rate_limited] * 2)
      expect(published).to have_been_made.once
      expect(ending(turn)).to eq(%w[draft rate_limited])
    end

    it 'waits for whoever is taking the thread over, and publishes nothing then' do
      turn
      theirs = Inclamo::MetaCommentThread.find(thread.id)

      waited, taken, code = one_held(theirs, :owner, -> { Inclamo::Meta::ThreadOwnership.take(theirs, colleague) }, -> { approve })

      expect([waited, taken, code]).to eq([true, true, :taken_over])
      expect(ending(turn)).to eq(%w[cancelled taken_over])
      nothing_published
    end

    it 'either publishes or takes over, and never publishes after a take-over' do
      10.times do |round|
        comment = taken("1001_#{round + 20}")
        stub_write("1001_#{round + 20}/comments", { id: "1001_9#{round}" })
        draft = ai_turn(comment)
        code, taken = together(-> { approve(draft: draft) }, -> { Inclamo::Meta::ThreadOwnership.take(comment.thread.reload, colleague) })

        expect(taken).to be(true)
        expect([code, ending(draft)]).to eq([nil, ['sent', nil]]).or eq([:taken_over, %w[cancelled taken_over]])
        expect(published("1001_#{round + 20}/comments")).to have_been_made.times(code ? 0 : 1)
        Inclamo::Meta::ThreadOwnership.return_to_ai(comment.thread.reload)
      end
    end
  end
end
