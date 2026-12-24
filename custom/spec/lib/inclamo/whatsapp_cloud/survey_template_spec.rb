# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_template_stubs')

RSpec.describe Inclamo::WhatsappCloud::SurveyTemplate, type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create_whatsapp_inbox(account) }
  let(:address) { WhatsappTemplateStubs::LISTED }
  let(:current) { "customer_satisfaction_survey_#{inbox.id}" }
  let(:calls) { [] }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    inbox.update!(csat_config: { 'template' => { 'name' => current, 'template_id' => '1', 'language' => 'en' } })
    stub_request(:get, address).with(query: { name: current }).to_return(json(data: [{ id: '1', name: current, status: 'APPROVED', language: 'en' }]))
    stub_request(:delete, address).with(query: { name: current }).to_return { |request| answer(request, success: true) }
  end

  def json(**body)
    { status: 200, body: body.to_json, headers: { 'Content-Type' => 'application/json' } }
  end

  def answer(request, **body)
    calls << request.method
    json(**body)
  end

  def replace(as: administrator)
    post "/api/v1/accounts/#{account.id}/inboxes/#{inbox.id}/csat_template",
         params: { template: { message: 'How did we do?', language: 'en' } }, headers: as.create_new_auth_token, as: :json
    inbox.reload.csat_config['template']['name']
  end

  it 'makes the new one first and then deletes the old one' do
    stub_request(:post, address).to_return { |request| answer(request, id: '2') }

    expect(replace).to eq("#{current}_1")
    expect(response).to have_http_status(:created)
    expect(calls).to eq(%i[post delete])
  end

  it 'keeps the one in use when Meta refuses the new one' do
    stub_request(:post, address).to_return(status: 400, body: template_error(100, words: 'The text breaks the rules.'))

    expect(replace).to eq(current)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to eq('The text breaks the rules.')
    expect(calls).to eq([])
  end

  # Meta names the token in its sentences about a token.
  describe "a refusal of Meta's" do
    let(:written) { StringIO.new }
    let(:token) { WhatsappTemplateStubs::TOKEN }
    let(:error) { { message: "Malformed access token #{token}", type: 'OAuthException', code: 190, error_subcode: 463, fbtrace_id: 'TRACE' } }

    before { allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(written)) }

    def refuse(body, status: 401)
      stub_request(:post, address).to_return(status: status, body: body.is_a?(String) ? body : body.to_json)
      replace
      response.parsed_body
    end

    it 'is shown and logged with its sentence and code, and nothing secret' do
      expect(refuse({ error: error })).to eq('error' => 'Malformed access token [FILTERED]',
                                             'details' => { 'code' => 190, 'subcode' => 463, 'type' => 'OAuthException' })
      expect(written.string).to include('WhatsApp template creation failed: 401', 'Malformed access token [FILTERED]', 'TRACE')

      shown = refuse({ error: { **error, error_user_title: "For #{token}", error_user_msg: "No #{token}" } })
      expect(shown).to include('error' => 'No [FILTERED]', 'details' => hash_including('title' => 'For [FILTERED]'))
      expect(response.body + written.string).not_to include(token)
    end

    it 'is not shown when it is none of the answers Meta gives' do
      ['<html>EAAsomethingElse01</html>', "\"#{token}\"", "{\"error\":\"#{token}\"}", "[\"#{token}\"]", ''].each do |body|
        expect(refuse(body, status: 502)['error']).to eq('Template creation failed')
        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.body).not_to include('html')
      end
      expect(response.body + written.string).not_to match(/#{token}|EAAsomethingElse01/)
    end

    it 'to delete the old template is logged the same way' do
      stub_request(:post, address).to_return(json(id: '2'))
      stub_request(:delete, address).with(query: { name: current }).to_return(status: 401, body: { error: error }.to_json)

      expect(replace).to eq("#{current}_1")
      expect(written.string).to include('Failed to delete existing CSAT template', 'Malformed access token [FILTERED]')
      expect(written.string).not_to include(token)
    end
  end

  it 'uses the new one although the old one could not be deleted' do
    stub_request(:post, address).to_return { |request| answer(request, id: '2') }
    stub_request(:delete, address).with(query: { name: current }).to_timeout

    expect(replace).to eq("#{current}_1")
    expect(response).to have_http_status(:created)
  end

  it 'is made by an administrator only; an agent of the inbox sees it' do
    expect(replace(as: agent)).to eq(current)
    expect(response).to have_http_status(:unauthorized)
    expect(a_request(:post, address)).not_to have_been_made

    get "/api/v1/accounts/#{account.id}/inboxes/#{inbox.id}/csat_template", headers: agent.create_new_auth_token
    expect(response.parsed_body).to include('template_exists' => true, 'status' => 'APPROVED')
  end
end
