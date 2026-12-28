# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_turn_stubs')

# Who answers a shopper, and what a member does with the AI's drafts. What
# becomes of a draft in every case is in comment_drafts_spec.rb: here is who may
# ask for it, how it is answered, and what the threads show of it.
RSpec.describe 'Inclamo AI turns on comments API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Oleh') }
  let(:colleague) { create(:user, account: account, role: :agent, display_name: 'Iryna') }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:stranger) { create(:user, account: account, role: :agent) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent, colleague]) }
  let(:setup) { set_up_comments(inbox) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }
  let(:turn) { ai_turn(question) }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta" }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
    connect_ai_agent(account, [])
  end

  def taken(id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  def ask(path, as: agent, **params)
    get "#{url}/#{path}", params: params, headers: as.create_new_auth_token
    response.parsed_body
  end

  def press(path, as: agent, **params)
    post "#{url}/#{path}", params: params, headers: as.create_new_auth_token, as: :json
    response.parsed_body
  end

  def shown(as: agent)
    ask("comment-threads/#{thread.id}", as: as)
  end

  def approve(draft = turn, text: 'Yes, 99 EUR', operation_id: 'first', **)
    press("comment-turns/#{draft.id}/approve", text: text, operation_id: operation_id, **)
  end

  def refused(code, status)
    [response.status, response.parsed_body['error']] == [status, code] && response.parsed_body['message'].present? &&
      response.parsed_body['message'].exclude?('ranslation missing')
  end

  def stub_reply(id = '1001_900')
    stub_request(:post, /\A#{Regexp.escape("#{MetaStubs::GRAPH}/1001_1/comments")}(?:\?|\z)/).to_return(status: 200, body: { id: id }.to_json)
  end

  describe 'a thread' do
    it 'has the draft with its marker, its category and the comment it answers' do
      turn

      expect(shown).to include(
        'owner' => { 'kind' => 'ai', 'id' => nil, 'name' => nil }, 'urgent' => false, 'handoff_reason' => nil,
        'ai' => { 'available' => true, 'problem' => nil }, 'ai_left' => nil,
        'draft' => { 'turn_id' => turn.id, 'target_id' => question.id, 'text' => 'Yes, 99 EUR', 'marker' => '(AI assistant)',
                     'category' => 'product_question', 'state' => 'draft', 'due_at' => nil, 'problem' => nil }
      )
      card = ask('comment-threads')['threads'].sole
      expect(card).to eq(shown.except('comments', 'answer'))
    end

    it 'has a reply that waits, with the reason and the time, and no turn in any other state' do
      waiting = ai_turn(question, state: 'waiting', problem: 'limit', due_at: Time.utc(2026, 12, 2, 12), language: 'uk')
      expect(shown['draft']).to include('state' => 'waiting', 'problem' => 'limit', 'due_at' => '2026-12-02T12:00:00Z', 'marker' => '(ШІ-асистент)')

      (Inclamo::MetaCommentTurn::STATES - %w[draft waiting]).each do |state|
        waiting.update!(state: state)
        expect(shown['draft']).to be_nil, state
      end
    end

    it 'says who has it, and why the team was given it, urgent only until it is answered' do
      Inclamo::Meta::ThreadOwnership.hand_over(thread, reason: 'complaint', urgent: true)
      expect(shown).to include('owner' => a_hash_including('kind' => 'team', 'name' => nil), 'handoff_reason' => 'complaint', 'urgent' => true)

      question.update!(answered_at: Time.current)
      expect(shown).to include('handoff_reason' => 'complaint', 'urgent' => false)
    end

    it 'says that the AI has left the comments alone, until something is asked again' do
      left = ai_turn(question, state: 'skipped', category: 'spam', text: nil)
      expect(shown['ai_left']).to eq('reason' => 'skipped', 'category' => 'spam')

      taken('1001_2', at: MetaCommentStubs::WRITTEN_AT + 1.minute)
      expect(shown['ai_left']).to be_nil

      left.update!(created_at: Time.current)
      ai_turn(question, state: 'asked')
      expect(shown['ai_left']).to be_nil
    end

    it 'says that the AI had no answer where nobody is called for that, and is among what needs a reply, not among what was handed over' do
      ai_turn(question, state: 'skipped', category: 'link_request', problem: 'no_answer', text: nil)

      expect(shown).to include('ai_left' => { 'reason' => 'no_answer', 'category' => 'link_request' }, 'status' => 'needs_reply',
                               'owner' => a_hash_including('kind' => 'ai'), 'handoff_reason' => nil)
      expect(ask('comment-threads')['counts']).to include('all' => 1, 'needs_reply' => 1, 'handed' => 0)
    end

    it 'goes on saying why the AI left a comment when the next one goes again while the AI is at it' do
      why = { 'reason' => 'no_answer', 'category' => 'product_question' }
      ai_turn(question, state: 'skipped', problem: 'no_answer', text: nil)

      %w[deleted hidden].each_with_index do |state, index|
        second = taken("1001_#{index + 2}", at: MetaCommentStubs::WRITTEN_AT + 1.minute)
        asked = Inclamo::Meta::CommentTurns.ask(thread.reload, asked_by: 'comment')
        expect([state, shown['ai_left']]).to eq([state, nil])

        second.update!(state: state)
        Inclamo::MetaCommentTurn.where(id: asked.id).end_overtaken
        expect([state, ending(asked), shown['ai_left']]).to eq([state, ['cancelled', "comment_#{state}"], why])
      end
    end

    it 'does not say it while the AI is to be asked anew for a person, also of a comment from before the AI was connected' do
      ai_turn(question, state: 'skipped', problem: 'no_answer', text: nil)
      ai_turn(question, state: 'stale', problem: 'binding_changed', asked_by: 'person', user: agent)
      expect(shown['ai_left']).to be_nil

      question.update!(created_at: 2.days.ago)
      expect(shown['ai_left']).to be_nil
    end

    it 'says nothing of the kind of an answered question, or once somebody has taken the comments over' do
      ai_turn(question, state: 'skipped', category: 'spam', text: nil)
      Inclamo::Meta::ThreadOwnership.take(thread, agent)
      expect(shown['ai_left']).to be_nil

      Inclamo::Meta::ThreadOwnership.return_to_ai(thread.reload)
      expect(shown['ai_left']).to be_nil

      ai_turn(question, state: 'skipped', category: 'spam', text: nil)
      question.update!(answered_at: Time.current)
      expect(shown['ai_left']).to be_nil
    end

    it 'says that a comment from before the AI was connected is not asked about any more' do
      question.update!(created_at: 2.days.ago)
      expect(shown['ai_left']).to eq('reason' => 'not_asked', 'category' => nil)

      # The AI is asked about what is a day old at most, and about all that came after it.
      question.update!(created_at: 2.hours.ago)
      expect(shown['ai_left']).to be_nil
      question.update!(created_at: 2.days.ago)
      Inclamo::AiConnection.active_for(account.id).update!(connected_at: 3.days.ago)
      expect(shown['ai_left']).to be_nil
    end

    it 'is the team’s once the person who had it is deleted' do
      Inclamo::Meta::ThreadOwnership.take(thread, colleague)
      thread.reload.update!(assignee_id: nil)

      expect(shown['owner']).to eq('kind' => 'team', 'id' => nil, 'name' => nil)
    end

    it 'says that there is no AI service, with nothing of it left once it is disconnected' do
      turn
      stub_ai_removal
      resolve_ai_service_publicly
      Inclamo::Ai::Disconnect.call(account: account)

      expect(shown).to include('ai' => { 'available' => false, 'problem' => 'not_connected' }, 'draft' => nil, 'status' => 'needs_reply')
      expect(ask('comment-threads')['counts']).to include('needs_reply' => 1, 'drafts' => 0)
    end

    it 'marks the replies that began as the AI’s, whoever sent them' do
      question
      sent = { '1001_901' => agent, '1001_902' => nil, '1001_903' => colleague }.map.with_index(1) do |(id, user), minute|
        take_comments(setup, remote_comment(id, by: MetaCommentStubs::STORE, text: "Reply #{id}", at: MetaCommentStubs::WRITTEN_AT + minute.minutes,
                                                parent_id: '1001_1', parent_author_id: MetaCommentStubs::ALICE.first))
        question.actions.create!(operation_id: id, kind: 'reply', text: "Reply #{id}", user: user, state: 'done', external_id: id)
      end
      sent.first(2).each { |action| ai_turn(question, state: 'sent', action: action) }

      expect(shown['comments'].map { |one| [one['own'], one['by_ai'], one.dig('sent_by', 'name')] })
        .to eq([[false, false, nil], [true, true, 'Oleh'], [true, true, nil], [true, false, 'Iryna']])
    end
  end

  describe 'where the operator has the AI off for comments' do
    around { |example| offering_comments(ai: '0') { example.run } }

    it 'says that there is no AI service, and nothing of what the AI wrote before' do
      take_comments(setup, remote_comment('1001_1'),
                    remote_comment('1001_901', by: MetaCommentStubs::STORE, text: 'Yes', at: MetaCommentStubs::WRITTEN_AT + 1.minute,
                                               parent_id: '1001_1', parent_author_id: MetaCommentStubs::ALICE.first))
      reply = question.actions.create!(operation_id: 'a', kind: 'reply', text: 'Yes', state: 'done', external_id: '1001_901')
      ai_turn(question, state: 'sent', action: reply)

      expect(shown).to include('ai' => { 'available' => false, 'problem' => 'not_connected' }, 'ai_left' => nil, 'draft' => nil)
      expect(shown['comments'].pluck('by_ai')).to eq([false, false])
    end

    it 'prepares no draft and publishes none' do
      reply = stub_reply

      press("comment-threads/#{thread.id}/draft")
      expect(refused('ai_unavailable', 409)).to be(true)
      expect(thread.turns).to be_empty

      approve
      expect(refused('ai_unavailable', 409)).to be(true)
      expect(ending(turn)).to eq(%w[cancelled ai_disconnected])
      expect(reply).not_to have_been_requested
    end
  end

  describe 'the filters' do
    def found(filter, as: agent)
      ask('comment-threads', as: as, filter: filter)['threads'].map { |one| one['author']['name'] }
    end

    it 'find the drafts, and what was handed to people and still waits, with the numbers beside them' do
      people = %w[Draft Waiting Team Mine Answered].each_with_index.to_h do |name, index|
        [name, taken("1001_#{index}", by: ["80#{index}", name], at: MetaCommentStubs::WRITTEN_AT + index.minutes)]
      end
      ai_turn(people['Draft'])
      ai_turn(people['Waiting'], state: 'waiting')
      %w[Team Answered].each { |name| Inclamo::Meta::ThreadOwnership.hand_over(people[name].thread, reason: 'complaint') }
      Inclamo::Meta::ThreadOwnership.take(people['Mine'].thread, agent)
      people['Answered'].update!(answered_at: Time.current)

      expect(%w[drafts handed].index_with { |filter| found(filter) }).to eq('drafts' => ['Draft'], 'handed' => %w[Mine Team])
      expect(ask('comment-threads')['counts']).to eq('all' => 5, 'needs_reply' => 4, 'answered' => 1, 'hidden' => 0, 'drafts' => 1, 'handed' => 2)
      expect(ask('comment-threads', query: 'Team')['counts']).to include('drafts' => 0, 'handed' => 1)
      expect(ask('comment-threads', as: stranger)['counts'].values.uniq).to eq([0])
    end

    it 'lose a draft with the approval, the rejection or the deletion that ends it' do
      stub_reply
      endings = {
        approved: -> { approve(ai_turn(question), as: administrator) },
        rejected: -> { press("comment-turns/#{ai_turn(question.tap { |one| one.update!(answered_at: nil) }).id}/reject") },
        deleted: -> { ai_turn(question) && Inclamo::Meta::CommentIntake.new(setup).remove('1001_1', at: Time.current) }
      }
      counts = endings.transform_values do |ending|
        ending.call
        ask('comment-threads')['counts']['drafts']
      end

      expect(counts).to eq(approved: 0, rejected: 0, deleted: 0)
    end
  end

  describe 'taking a thread over and returning it' do
    before do
      question
      allow(Inclamo::Meta::CommentTurns).to receive(:later)
    end

    it 'is for an agent and for an administrator, and the thread says who has it now' do
      turn

      taken_over = press("comment-threads/#{thread.id}/take")['thread']
      expect(response).to have_http_status(:ok)
      expect(taken_over).to include('owner' => { 'kind' => 'person', 'id' => agent.id, 'name' => 'Oleh' }, 'draft' => nil)
      expect(ending(turn)).to eq(%w[cancelled taken_over])

      expect(press("comment-threads/#{thread.id}/take", as: administrator)['thread']['owner']).to include('id' => administrator.id)
      returned = press("comment-threads/#{thread.id}/return", as: colleague)['thread']
      expect(returned).to include('owner' => a_hash_including('kind' => 'ai'), 'draft' => nil)
      expect(a_request(:post, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'has the AI look at what still waits, once for one return' do
      Inclamo::Meta::ThreadOwnership.take(thread, agent)

      2.times { press("comment-threads/#{thread.id}/return") }

      expect(Inclamo::Meta::CommentTurns).to have_received(:later).once
    end
  end

  describe 'asking for a draft' do
    it 'asks the AI service for the person, and says why it does not' do
      allow(Inclamo::Meta::CommentTurns).to receive(:ask).and_return(turn)
      expect(press("comment-threads/#{thread.id}/draft")['thread']).to include('id' => thread.id)
      expect(response).to have_http_status(:accepted)
      expect(Inclamo::Meta::CommentTurns).to have_received(:ask).with(thread, asked_by: 'person', user: agent)

      %i[no_question ai_unavailable turn_open].each do |code|
        allow(Inclamo::Meta::CommentTurns).to receive(:ask).and_return(code)
        press("comment-threads/#{thread.id}/draft")
        expect(refused(code.to_s, 409)).to be(true), code.to_s
      end
    end
  end

  describe 'a draft' do
    it 'is published in the words of the person, and the thread stays with the AI' do
      reply = stub_reply

      given = approve(text: 'Yes, and in brown')['thread']

      expect(response).to have_http_status(:ok)
      expect(reply.with(body: hash_including('message' => 'Yes, and in brown (AI assistant)'))).to have_been_requested.once
      expect(given).to include('status' => 'answered', 'draft' => nil, 'owner' => a_hash_including('kind' => 'ai'))
      expect(given['comments'].last).to include('own' => true, 'by_ai' => true, 'text' => 'Yes, and in brown (AI assistant)',
                                                'sent_by' => { 'id' => agent.id, 'name' => 'Oleh' })

      expect(approve(text: 'Another one', operation_id: 'second', as: colleague)['thread']).to eq(given)
      expect(response).to have_http_status(:ok)
      expect(reply).to have_been_requested.once
    end

    it 'is rejected, and the question goes on waiting' do
      given = press("comment-turns/#{turn.id}/reject")['thread']

      expect(response).to have_http_status(:ok)
      expect(given).to include('status' => 'needs_reply', 'draft' => nil, 'owner' => a_hash_including('kind' => 'ai'))
      approve
      expect(refused('turn_not_open', 409)).to be(true)
    end

    it 'is refused with a code, words and a status of its own' do
      drafts = instance_double(Inclamo::Meta::CommentDrafts)
      allow(Inclamo::Meta::CommentDrafts).to receive(:new).and_return(drafts)
      codes = { text_empty: 422, comment_deleted: 409, comment_hidden: 409, taken_over: 409, binding_changed: 409, ai_unavailable: 409,
                turn_not_open: 409, answered_meanwhile: 409, already_sending: 409, outcome_unknown: 409, rate_limited: 502, not_found: 404 }
      codes.each do |code, status|
        allow(drafts).to receive(:approve).and_raise(Inclamo::Meta::CommentActions::Refused, code)
        approve
        expect(refused(code.to_s, status)).to be(true), code.to_s
        expect(response.parsed_body['message']).not_to include('%{')
      end
    end

    it 'needs a name for the operation, as a reply does' do
      [nil, '', 'a b', 'a' * 101].each do |operation_id|
        approve(operation_id: operation_id)
        expect(refused('invalid_operation', 422)).to be(true)
      end
      expect(ending(turn)).to eq(['draft', nil])
    end

    it 'keeps its words out of the request log' do
      stub_reply
      turn
      parameters = []
      ActiveSupport::Notifications.subscribed(->(event) { parameters << event.payload[:params] }, 'start_processing.action_controller') do
        approve(text: 'A word in public')
      end

      expect(parameters.sole).to include('text' => '[FILTERED]', 'operation_id' => 'first')
    end
  end

  describe 'who may' do
    let(:every_call) do
      ["comment-threads/#{thread.id}/take", "comment-threads/#{thread.id}/return", "comment-threads/#{thread.id}/draft",
       "comment-turns/#{turn.id}/approve", "comment-turns/#{turn.id}/reject"]
    end

    def each_call(paths = every_call, **)
      paths.each do |path|
        press(path, text: 'Yes', operation_id: 'first', **)
        yield path
      end
      expect(meta_calls).not_to have_been_made
      expect([ending(turn), thread.reload.owner_revision]).to eq([['draft', nil], 0])
    end

    it 'is a member of the inbox only, and the others learn nothing' do
      each_call(as: stranger) { |path| expect(refused('not_found', 404)).to be(true), path }
      each_call(every_call.map { |path| path.sub(/\d+/, '999999999') }) { |path| expect(refused('not_found', 404)).to be(true), path }
    end

    it 'is nobody of another account, whatever the numbers they ask for' do
      other = create(:account)
      other_member = create(:user, account: other, role: :administrator)
      create_page_inbox(other)

      every_call.each do |path|
        post "/api/v1/accounts/#{other.id}/inclamo/meta/#{path}", params: { text: 'Yes', operation_id: 'first' },
                                                                  headers: other_member.create_new_auth_token, as: :json
        expect(refused('not_found', 404)).to be(true), path
      end
      expect(ending(turn)).to eq(['draft', nil])
    end

    it 'was the member until the inbox was taken from them' do
      turn
      InboxMember.where(user: agent).delete_all
      each_call { |path| expect(refused('not_found', 404)).to be(true), path }
    end

    it 'is nobody in an account that is not offered comments' do
      turn
      offering_comments(accounts: '0') { each_call { |path| expect(refused('not_offered', 404)).to be(true), path } }
    end

    it 'is asked for a sign-in' do
      every_call.each do |path|
        post "#{url}/#{path}", params: {}, as: :json
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end
end
