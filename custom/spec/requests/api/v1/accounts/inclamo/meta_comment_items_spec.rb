# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# What becomes of an action in every case is in comment_actions_spec.rb: here
# is who may ask for it, and how it is answered.
RSpec.describe 'Inclamo public actions on comments API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Oleh') }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let(:setup) { set_up_comments(inbox) }
  let(:question) do
    take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', text: 'And in brown?', at: MetaCommentStubs::WRITTEN_AT + 1.minute))
    stored_comment(setup, '1001_1')
  end
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta/comment-items" }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
  end

  def act(verb, path, as: agent, **params)
    public_send(verb, "#{url}/#{path}", params: params, headers: as.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def reply(id = question.id, text: 'Yes, 99 EUR', operation_id: 'first', **)
    act(:post, "#{id}/replies", text: text, operation_id: operation_id, **)
  end

  def refused(code, status)
    [response.status, response.parsed_body['error']] == [status, code] && response.parsed_body['message'].present? &&
      response.parsed_body['message'].exclude?('ranslation missing')
  end

  def stub_write(path, answer, verb: :post, status: 200)
    stub_request(verb, /\A#{Regexp.escape("#{MetaStubs::GRAPH}/#{path}")}(?:\?|\z)/).to_return(status: status, body: answer.to_json)
  end

  def writes
    a_request(:any, /graph\.facebook\.com/).with { |request| request.method != :get }
  end

  def comment_in(thread, id)
    thread['comments'].find { |one| one['id'] == id }
  end

  it 'answers a comment and gives the thread as it is then' do
    stub_write('1001_1/comments', { id: '1001_900' })

    thread = reply['thread']

    expect(response).to have_http_status(:created)
    own = thread['comments'].last
    expect(own).to include('own' => true, 'text' => 'Yes, 99 EUR', 'parent_id' => question.id, 'sent_by' => { 'id' => agent.id, 'name' => 'Oleh' })
    expect(thread).to include('status' => 'answered', 'last_comment' => a_hash_including('text' => 'Yes, 99 EUR', 'own' => true))

    expect(reply['thread']).to eq(thread)
    expect(response).to have_http_status(:created)
    expect(writes).to have_been_made.once
  end

  it 'refuses a second reply of somebody whose page does not show the first yet, and takes it once it does' do
    stub_write('1001_1/comments', { id: '1001_900' })
    own = reply['thread']['comments'].last

    colleague = create(:user, account: account, role: :agent)
    create(:inbox_member, inbox: inbox, user: colleague)
    reply(text: 'No, sold out', operation_id: 'second', seen: 0, as: colleague)
    expect(refused('answered_meanwhile', 409)).to be(true)
    expect(writes).to have_been_made.once

    stub_write('1001_1/comments', { id: '1001_901' })
    reply(text: 'No, sold out', operation_id: 'second', seen: own['id'], as: colleague)
    expect(response).to have_http_status(:created)
  end

  it 'hides, shows and deletes one comment of two' do
    question
    stub_write('1001_1', { success: true })
    stub_write('1001_1', { success: true }, verb: :delete)

    states = [[:post, 'hide'], [:post, 'show'], [:delete, nil]].map do |verb, action|
      thread = act(verb, [question.id, action].compact.join('/'))['thread']
      expect(response).to have_http_status(:ok)
      thread['comments'].map { |one| one.values_at('state', 'text') }
    end

    sibling = ['visible', 'And in brown?']
    expect(states).to eq([[['hidden', 'How much?'], sibling], [['visible', 'How much?'], sibling], [['deleted', nil], sibling]])
  end

  describe 'refusals' do
    it 'have a code, words and a status of their own' do
      actions = instance_double(Inclamo::Meta::CommentActions)
      allow(Inclamo::Meta::CommentActions).to receive(:new).and_return(actions)
      codes = { text_empty: 422, text_too_long: 422, text_variables: 422, text_contact_details: 422, text_order: 422, comment_deleted: 409,
                permission_missing: 422, reconnect: 422, rate_limited: 502, meta_refused: 422, meta_unavailable: 502, outcome_unknown: 409,
                already_sending: 409, not_found: 404, under_hidden: 409, answered_meanwhile: 409 }
      codes.each do |code, status|
        allow(actions).to receive(:reply).and_raise(Inclamo::Meta::CommentActions::Refused, code)
        reply
        expect(refused(code.to_s, status)).to be(true), code.to_s
        expect(response.parsed_body['message']).not_to match(/%\{|Meta/)
      end
    end

    it 'say which network it was, in the language of the account' do
      stub_write('1001_1/comments', meta_error(4), status: 400)
      expect(reply['message']).to start_with('Facebook is limiting the helpdesk')

      account.update!(locale: 'uk')
      expect(reply['message']).to start_with('Facebook тимчасово обмежує')
    end

    it 'are the same in both languages' do
      words = %w[en uk].map { |locale| I18n.t('inclamo.meta_comment_threads.errors', locale: locale) }

      expect(words.first.keys).to eq(words.last.keys)
      expect(words.map { |errors| errors.transform_values { |text| text.scan(/%\{\w+\}/) } }.uniq.size).to eq(1)
    end

    it 'are about the operation when it has no usable name' do
      [nil, '', 'a b', 'a' * 101].each do |operation_id|
        reply(operation_id: operation_id)
        expect(refused('invalid_operation', 422)).to be(true)
      end
      expect(Inclamo::MetaCommentAction.count).to eq(0)
    end

    it 'are about the text when it is none' do
      [{ nested: 'text' }, "\u0000"].each do |text|
        reply(text: text)
        expect(refused('text_empty', 422)).to be(true)
      end
    end
  end

  describe 'who may' do
    let(:stranger) { create(:user, account: account, role: :agent) }
    let(:every_action) { [[:post, 'hide'], [:post, 'show'], [:delete, nil], [:post, 'replies']] }

    def each_action(id = question.id, **)
      every_action.each do |verb, action|
        act(verb, [id, action].compact.join('/'), text: 'Yes', operation_id: 'first', **)
        yield
      end
      expect(meta_calls).not_to have_been_made
    end

    it 'is a member of the inbox only, and the others learn nothing' do
      each_action(as: stranger) { expect(refused('not_found', 404)).to be(true) }
      each_action(999_999_999) { expect(refused('not_found', 404)).to be(true) }
    end

    it 'is nobody for a comment of the store itself' do
      question
      take_comments(setup, remote_comment('1001_3', by: MetaCommentStubs::STORE, at: MetaCommentStubs::WRITTEN_AT + 1.hour, parent_id: '1001_1',
                                                    parent_author_id: MetaCommentStubs::ALICE.first))

      each_action(stored_comment(setup, '1001_3').id) { expect(refused('not_found', 404)).to be(true) }
    end

    it 'is nobody in an account that is not offered comments' do
      question
      offering_comments(accounts: '0') { each_action { expect(refused('not_offered', 404)).to be(true) } }
    end

    it 'was the member until the inbox was taken from them while they wrote' do
      question
      InboxMember.where(user: agent).delete_all

      each_action { expect(refused('not_found', 404)).to be(true) }
    end
  end

  it 'keeps the words of a reply out of the request log, and only them' do
    stub_write('1001_1/comments', { id: '1001_900' })
    question
    parameters = []
    logged = ActiveSupport::Notifications.subscribed(->(event) { parameters << event.payload[:params] }, 'start_processing.action_controller') do
      reply(text: 'A word in public')
      parameters
    end

    expect(logged.sole).to include('text' => '[FILTERED]', 'operation_id' => 'first')
    expect(logged.to_s).not_to include('A word in public')
  end
end
