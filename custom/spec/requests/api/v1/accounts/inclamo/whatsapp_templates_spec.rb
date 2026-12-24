# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/whatsapp_template_stubs')

RSpec.describe 'Inclamo WhatsApp message templates API', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:listed) { [meta_template(1, 'hello_world')] }
  let!(:inbox) { create_whatsapp_inbox(account, templates: listed) }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/whatsapp_templates" }
  let(:managed) { WhatsappTemplateStubs::MANAGED }
  let(:draft) do
    { name: 'order_shipped', language: 'en', category: 'UTILITY', body: 'Hello {{1}}, order {{2}} is on its way.', samples: %w[Anna 1001] }
  end

  def ask(verb, path = '', as: administrator, **params)
    public_send(verb, "#{url}#{path}", params: { inbox_id: inbox.id, **params }, headers: as.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def create_template(**)
    ask(:post, **draft, **)
  end

  def templates_of(one = inbox)
    Channel::Whatsapp.find(one.channel_id).message_templates
  end

  def refusal
    [response.parsed_body['error'], response.status]
  end

  def stub_creation(status: 200, body: { id: '777', status: 'PENDING', category: 'UTILITY' }.to_json)
    stub_request(:post, managed).to_return(status: status, body: body, headers: { 'Content-Type' => 'application/json' })
  end

  def stub_deletion(status: 200, body: '{"success":true}', id: '1', name: 'hello_world')
    stub_request(:delete, managed).with(query: { hsm_id: id, name: name }).to_return(status: status, body: body)
  end

  describe 'creating' do
    it 'sends Meta the template as its reference has it, and lists it at once' do
      request = stub_creation.with(
        headers: { 'Authorization' => "Bearer #{WhatsappTemplateStubs::TOKEN}", 'Content-Type' => 'application/json' },
        body: { name: 'order_shipped', language: 'en', category: 'UTILITY',
                components: [{ type: 'BODY', text: 'Hello {{1}}, order {{2}} is on its way.', example: { body_text: [%w[Anna 1001]] } }] }.to_json
      )

      answer = create_template

      expect(response).to have_http_status(:created)
      expect(request).to have_been_made.once
      expect(answer).to eq('template' => { 'id' => '777', 'name' => 'order_shipped', 'language' => 'en', 'category' => 'UTILITY',
                                           'status' => 'PENDING', 'rejected_reason' => nil,
                                           'body' => 'Hello {{1}}, order {{2}} is on its way.' })
      get "/api/v1/accounts/#{account.id}/inboxes/#{inbox.id}/message_templates", headers: administrator.create_new_auth_token
      expect(response.parsed_body['payload']).to eq(
        [*listed, { 'id' => '777', 'name' => 'order_shipped', 'language' => 'en', 'category' => 'UTILITY', 'status' => 'PENDING',
                    'parameter_format' => 'POSITIONAL',
                    'components' => [{ 'type' => 'BODY', 'text' => 'Hello {{1}}, order {{2}} is on its way.',
                                       'example' => { 'body_text' => [%w[Anna 1001]] } }] }]
      )
    end

    it 'drops the copy of the inbox a browser keeps' do
      stub_creation
      travel_to(1.minute.ago) { account.update_cache_key('inbox') }
      before = account.reload.cache_keys

      create_template

      expect(account.reload.cache_keys).not_to eq(before)
    end

    it 'believes Meta about the category and the status, and asks for the reason of a rejection' do
      stub_creation(body: { id: '777', status: 'REJECTED', category: 'MARKETING' }.to_json)
      stub_template_list([{ id: '777', rejected_reason: 'INCORRECT_CATEGORY' }], status: 'REJECTED', fields: 'id,rejected_reason')

      expect(create_template['template']).to include('status' => 'REJECTED', 'category' => 'MARKETING', 'rejected_reason' => 'INCORRECT_CATEGORY')
      expect(templates_of.last).to include('id' => '777', 'rejected_reason' => 'INCORRECT_CATEGORY')
    end

    it 'lists it in the inboxes of the same business account and in no other' do
      same = create_whatsapp_inbox(account)
      other = create_whatsapp_inbox(account, waba: '999')
      of_another_account = create_whatsapp_inbox(create(:account))
      stub_creation

      create_template

      expect([inbox, same, other, of_another_account].map { |one| templates_of(one).map { |template| template['name'] } })
        .to eq([%w[hello_world order_shipped], ['order_shipped'], [], []])
    end

    it 'makes one template of two clicks' do
      stub_creation
      create_template
      create_template

      expect(refusal).to eq(['duplicate_name', 409])
      expect(a_request(:post, managed)).to have_been_made.once
      expect(templates_of.size).to eq(2)
    end

    it 'makes one template of two clicks at the same moment' do
      second = nil
      stub_request(:post, managed).to_return do
        create_template(inbox_id: create_whatsapp_inbox(account).id)
        second = refusal
        { status: 200, body: { id: '777', status: 'PENDING', category: 'UTILITY' }.to_json }
      end

      Inclamo::WhatsappCloud::Templates.new(inbox.channel).create(Inclamo::WhatsappCloud::TemplateDraft.new(**draft))

      expect(second).to eq(['duplicate_name', 409])
      expect(a_request(:post, managed)).to have_been_made.once
    end

    it 'can be tried again after a refusal, and makes the same name in another language' do
      stub_creation(status: 400, body: template_error(100, words: 'Too many variables.'))
      create_template
      stub_creation
      create_template
      expect(response).to have_http_status(:created)

      stub_creation(body: { id: '778', status: 'PENDING', category: 'UTILITY' }.to_json)
      create_template(language: 'uk')
      expect(response).to have_http_status(:created)
      expect(templates_of.map { |one| one.values_at('name', 'language') }).to eq([%w[hello_world en], %w[order_shipped en], %w[order_shipped uk]])
    end

    it 'says that the name is taken when Meta says so' do
      stub_creation(status: 400, body: template_error(100, error_subcode: 2_388_024, words: 'There is already English content for this template.'))

      expect(create_template['message']).to eq('A template with this name in this language already exists or is being created. ' \
                                               'Refresh the list or choose another name.')
      expect(refusal).to eq(['duplicate_name', 409])
    end

    it 'does not ask Meta about a draft it would refuse' do
      { name: 'Order Shipped', language: 'English', category: 'AUTHENTICATION', body: 'Order {{1}}', samples: ['Anna'] }.each do |field, value|
        answer = create_template(field => value)
        expect(refusal).to eq(["invalid_#{field}", 422])
        expect(answer['message']).to be_present.and(satisfy { |words| words.exclude?('ranslation missing') })
      end
      expect(a_request(:any, /graph/)).not_to have_been_made
      expect(templates_of).to eq(listed)
    end

    it "gives Meta's own sentence without the secrets in it" do
      stub_creation(status: 400, body: template_error(100, words: "Refused for #{WhatsappTemplateStubs::TOKEN} and EAAsomebodysToken123."))
      expect(create_template['message']).to eq('Refused for [FILTERED] and [FILTERED].')
      expect(refusal).to eq(['refused_by_meta', 422])

      stub_creation(status: 403, body: template_error(200))
      expect(create_template['message']).to eq('(#100) Invalid parameter')

      stub_creation(status: 400, body: 'nothing Meta would say')
      expect(create_template['message']).to eq('Meta did not accept the request and gave no reason. Check the access token of this inbox.')
      expect(templates_of).to eq(listed)
    end

    it 'says when Meta gave no answer' do
      [[500, template_error(1)], [400, template_error(80_008)], [429, ''], [400, template_error(131_000, is_transient: true)], [200, '<html>'],
       [302, '']].each do |status, body|
        stub_creation(status: status, body: body)
        create_template
        expect(refusal).to eq(['unavailable', 502]), "#{status} #{body}"
      end
      [Net::ReadTimeout, Errno::ECONNREFUSED, SocketError, OpenSSL::SSL::SSLError].each do |failure|
        stub_request(:post, managed).to_raise(failure)
        create_template
        expect(refusal).to eq(['unavailable', 502]), failure.name
      end
      expect(templates_of).to eq(listed)
    end

    it 'sends nothing with a token no request can carry' do
      inbox.channel.update_columns(provider_config: inbox.channel.provider_config.merge('api_key' => "one\ntwo"))
      create_template
      expect(refusal).to eq(['refused_by_meta', 422])
    end

    it 'writes no token to the log' do
      stub_creation(status: 400, body: template_error(190, words: "Refused for #{WhatsappTemplateStubs::TOKEN}."))
      lines = []
      %i[info warn error].each { |level| allow(Rails.logger).to receive(level) { |line = nil, &block| lines << (line || block&.call).to_s } }
      create_template
      expect(lines.join).not_to include(WhatsappTemplateStubs::TOKEN)
    end
  end

  describe 'deleting' do
    let(:listed) { [meta_template(1, 'hello_world'), meta_template(2, 'hello_world', language: 'uk')] }

    it 'deletes this language only, here and in the inboxes of the same business account' do
      same = create_whatsapp_inbox(account, templates: listed)
      request = stub_deletion

      ask(:delete, id: '1', name: 'hello_world')

      expect(response).to have_http_status(:no_content)
      expect(request).to have_been_made.once
      expect([inbox, same].map { |one| templates_of(one).map { |template| template['id'] } }).to eq([['2'], ['2']])
    end

    it 'takes the parameters from the address too' do
      stub_deletion
      delete "#{url}?#{{ inbox_id: inbox.id, id: '1', name: 'hello_world' }.to_query}", headers: administrator.create_new_auth_token
      expect(response).to have_http_status(:no_content)
    end

    it 'asks Meta to delete nothing it was not told of exactly' do
      [{ id: '3', name: 'hello_world' }, { id: '1', name: 'other' }, { name: 'hello_world' }, { id: '1' },
       { id: '', name: 'hello_world' }].each do |params|
        ask(:delete, **params)
        expect(refusal).to eq(['not_found', 404]), params.inspect
      end
      expect(a_request(:delete, /graph/)).not_to have_been_made
    end

    it 'keeps the template when Meta did not delete it' do
      stub_deletion(status: 400, body: template_error(100, words: 'This template cannot be deleted.'))
      expect(ask(:delete, id: '1', name: 'hello_world')['message']).to eq('This template cannot be deleted.')
      expect(refusal).to eq(['refused_by_meta', 422])

      stub_deletion(body: '{"success":false}')
      ask(:delete, id: '1', name: 'hello_world')
      expect(refusal).to eq(['unavailable', 502])
      expect(templates_of).to eq(listed)
    end
  end

  describe 'refreshing' do
    it 'answers what Meta has now, with the reasons of rejections' do
      stub_template_list([meta_template(1, 'hello_world', status: 'PAUSED'), meta_template(5, 'sale', status: 'REJECTED', text: 'Buy now')])
      stub_template_list([{ id: '5', rejected_reason: 'ABUSIVE_CONTENT' }], status: 'REJECTED', fields: 'id,rejected_reason')

      expect(ask(:post, '/refresh')).to eq(
        'templates' => [
          { 'id' => '1', 'name' => 'hello_world', 'language' => 'en', 'category' => 'UTILITY', 'status' => 'PAUSED',
            'rejected_reason' => nil, 'body' => 'Thank you for your order.' },
          { 'id' => '5', 'name' => 'sale', 'language' => 'en', 'category' => 'UTILITY', 'status' => 'REJECTED',
            'rejected_reason' => 'ABUSIVE_CONTENT', 'body' => 'Buy now' }
        ]
      )
      expect(response).to have_http_status(:ok)
      expect(templates_of.map { |one| one['rejected_reason'] }).to eq([nil, 'ABUSIVE_CONTENT'])
    end

    it 'keeps the list and tells of the failure when Meta refuses or is silent' do
      stub_request(:get, WhatsappTemplateStubs::FIRST_PAGE).to_return(status: 401, body: template_error(190, words: 'The access token has expired.'))
      expect(ask(:post, '/refresh')).to eq('error' => 'refused_by_meta', 'message' => 'The access token has expired.')

      stub_request(:get, WhatsappTemplateStubs::FIRST_PAGE).to_timeout
      ask(:post, '/refresh')
      expect(refusal).to eq(['unavailable', 502])
      expect(templates_of).to eq(listed)
    end
  end

  describe 'who may and where' do
    def every_call(**params)
      [[:post, '', draft], [:delete, '', { id: '1', name: 'hello_world' }], [:post, '/refresh', {}]].map do |verb, path, facts|
        ask(verb, path, **facts, **params)
        refusal
      end
    end

    it 'is for administrators only, those of the inbox too' do
      create(:inbox_member, inbox: inbox, user: agent)
      expect(every_call(as: agent)).to all(eq(['forbidden', 403]))
      expect(response.parsed_body['message']).to eq('Only administrators can manage message templates.')

      post url, params: { inbox_id: inbox.id, **draft }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it "does not find another account's inbox, or none" do
      foreign = create_whatsapp_inbox(create(:account), templates: listed)
      [foreign.id, 0, nil, 'x', { a: 1 }].each { |id| expect(every_call(inbox_id: id)).to all(eq(['not_found', 404])), id.inspect }
      expect(templates_of(foreign)).to eq(listed)
    end

    it 'is for numbers of the Cloud API' do
      others = [create(:inbox, account: account),
                create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false).inbox,
                create(:channel_twilio_sms, medium: :whatsapp, account: account).inbox]
      others.each { |one| expect(every_call(inbox_id: one.id)).to all(eq(['not_whatsapp_cloud', 422])) }
    end
  end

  it 'has every sentence in Ukrainian' do
    errors = %i[en uk].index_with { |locale| I18n.t('inclamo.whatsapp_templates.errors', locale: locale) }
    expect(errors[:uk].keys).to eq(errors[:en].keys)
    account.update!(locale: 'uk')
    expect(create_template(body: '')['message']).to eq(errors[:uk][:invalid_body])
  end
end
