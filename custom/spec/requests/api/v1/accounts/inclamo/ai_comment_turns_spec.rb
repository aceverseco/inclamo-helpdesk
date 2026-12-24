# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe 'What the AI agent decides about comments', type: :request do
  let(:account) { create(:account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }
  let(:question) do
    take_comments(setup, remote_comment('1001_1'))
    stored_comment(setup, '1001_1')
  end
  let(:turn) { ai_turn(question, state: 'asked', text: nil, category: nil, language: nil) }
  let!(:bot) { connect_ai_agent(account, []).agent_bot }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def decide(to: turn.uuid, in_account: account, token: bot.access_token.token, **said)
    body = { category: 'product_question', disposition: 'reply', urgent: false, covers: turn.covers, target: question.id,
             text: 'Thank you for asking', language: 'en' }.merge(said)
    post "/api/v1/accounts/#{in_account.id}/inclamo/comment-turns/#{to}/decision", params: body, headers: { api_access_token: token }, as: :json
    [response.status, *response.parsed_body.values_at('state', 'error', 'reason').compact]
  end

  it 'takes a decision once' do
    expect(decide).to eq([201, 'draft'])
    expect(decide).to eq([409, 'turn_not_open'])
    expect(response.parsed_body['message']).to eq(I18n.t('inclamo.ai_agent.errors.turn_not_open'))
  end

  it 'hands over what is said to the team, and leaves a question without an answer where the administrator wants that' do
    expect(decide(category: 'team_request', disposition: 'handoff', text: nil)).to eq([201, 'handed'])
    expect(question.thread.reload).to have_attributes(owner: 'team', handoff_reason: 'team_request', urgent: false)

    Inclamo::Meta::ThreadOwnership.return_to_ai(question.thread)
    setup.update!(no_answer: 'skip')
    next_turn = ai_turn(question, state: 'asked', text: nil, category: nil, language: nil)
    expect(decide(to: next_turn.uuid, disposition: 'handoff', text: nil)).to eq([201, 'skipped'])
    expect(question.thread.reload.owner).to eq('ai')
  end

  it 'says what is wrong with a decision' do
    expect(decide(category: 'praise')).to eq([422, 'invalid_decision'])
    expect(decide(text: 'It costs 5 EUR')).to eq([422, 'no_product_facts'])
    expect(decide(text: 'See https://evil.example.net')).to eq([422, 'unsafe_text', 'web_address'])
    expect(response.parsed_body['message']).to be_present
  end

  it 'is for the bot of the connection alone' do
    member = create(:user, account: account, role: :administrator)
    other_bot = create(:agent_bot, account: account)

    [member.access_token.token, other_bot.access_token.token, 'nothing', nil].each do |token|
      expect(decide(token: token).first).to eq(401)
    end
    post "/api/v1/accounts/#{account.id}/inclamo/comment-turns/#{turn.uuid}/decision", headers: member.create_new_auth_token, as: :json
    expect(response).to have_http_status(:unauthorized)

    Inclamo::AiConnection.active_for(account.id).update!(state: 'disconnected')
    expect(decide.first).to eq(401)
    expect(turn.reload.state).to eq('asked')
  end

  it 'knows no turn of another account, and none that is made up' do
    other = create(:account)
    foreign_bot = connect_ai_agent(other, []).agent_bot

    expect(decide(in_account: other, token: foreign_bot.access_token.token)).to eq([404, 'not_found'])
    expect(decide(in_account: other).first).to eq(401)
    expect(decide(to: SecureRandom.uuid)).to eq([404, 'not_found'])
    expect(decide(to: turn.id)).to eq([404, 'not_found'])
    expect(offering_comments(accounts: '') { decide }).to eq([404, 'not_found'])
    expect(turn.reload.state).to eq('asked')
  end

  it 'takes no body that is not a decision' do
    ['[]', '"x"', '{}'].each do |body|
      post "/api/v1/accounts/#{account.id}/inclamo/comment-turns/#{turn.uuid}/decision",
           params: body, headers: { 'api_access_token' => bot.access_token.token, 'CONTENT_TYPE' => 'application/json' }
      expect([body, response.status]).to eq([body, 422])
    end
  end

  it 'keeps the words of the reply out of the log' do
    lines = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::TaggedLogging.new(Logger.new(lines)))
    logger = ActionController::Base.logger
    ActionController::Base.logger = Rails.logger

    decide(text: 'A sentence nobody logs')

    expect(lines.string).to include('product_question').and include('[FILTERED]')
    expect(lines.string).not_to include('A sentence nobody logs')
  ensure
    ActionController::Base.logger = logger
  end
end
