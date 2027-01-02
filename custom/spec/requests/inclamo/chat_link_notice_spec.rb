# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/provisioning_requests')
require Rails.root.join('custom/spec/support/site_pages')
require Rails.root.join('custom/spec/support/pages_without_scripts')

# What the helpdesk tells the chat of a website account to say on the page its
# link opens (capability website-account-agent-connection). The words, and that
# a frame has none, are the widget's: widget/inclamo/specs/LinkNotice.spec.js.
RSpec.describe 'The notice of a chat opened by its link', type: :request do
  include_context 'with app provisioning'
  include_context 'with pages without scripts'
  include AiServiceStubs
  include SitePages

  let(:account) { account_with_site(website_url: nil) }
  let(:inbox) { account.inboxes.find_by!(channel_type: 'Channel::WebWidget') }

  around { |example| with_modified_env(INCLAMO_SIGNUP_PRIVACY_URL: nil, INCLAMO_SIGNUP_PRIVACY_URL_UK: nil) { example.run } }

  before { GlobalConfig.clear_cache }
  after { GlobalConfig.clear_cache }

  def notice(of: inbox, as: 'document', **params)
    get '/widget', params: { website_token: of.channel.website_token, **params }, headers: { 'Sec-Fetch-Dest' => as }.compact
    expect(response).to have_http_status(:ok)
    JSON.parse(response.body[/^ *linkNotice: (.+),$/, 1])
  end

  def name_installation(name)
    InstallationConfig.find_or_initialize_by(name: 'INSTALLATION_NAME').update!(value: name)
  end

  # The name under the chat of the page just opened ("Powered by").
  def name_of_the_mark
    JSON.parse(response.body[/window\.globalConfig = (.+)$/, 1])['INSTALLATION_NAME']
  end

  it 'says who handles the messages and that the page keeps its visitor in a cookie' do
    expect(notice).to eq('ai' => false, 'handled_by' => 'Inclamo', 'cookie' => true, 'privacy_urls' => {})
  end

  it 'says that an AI answers while the AI agent is connected to this inbox, also while its service is down' do
    connection = connect_ai_agent(account, [inbox])
    other = create(:channel_widget, account: account).inbox
    expect([notice['ai'], notice(of: other)['ai']]).to eq([true, false])

    connection.update!(state: 'failing')
    expect(notice['ai']).to be(true)
    connection.update!(state: 'disconnected')
    expect(notice['ai']).to be(false)
  end

  it 'says nothing of a cookie where the page sets none' do
    token = Widget::TokenService.new(payload: { source_id: SecureRandom.uuid, inbox_id: inbox.id }).generate_token

    expect([notice(as: nil), notice(as: 'iframe'), notice(cw_conversation: token)].pluck('cookie')).to eq([false, false, false])
  end

  it 'names the address of the privacy policy the operator set for each language, and no other text' do
    general = 'https://example.test/privacy'
    ukrainian = 'https://example.test/uk/privacy'

    with_modified_env(INCLAMO_SIGNUP_PRIVACY_URL: general) do
      expect(notice['privacy_urls']).to eq('en' => general, 'uk' => general)
      with_modified_env(INCLAMO_SIGNUP_PRIVACY_URL_UK: ukrainian) { expect(notice['privacy_urls']).to eq('en' => general, 'uk' => ukrainian) }
    end
    with_modified_env(INCLAMO_SIGNUP_PRIVACY_URL: 'javascript:alert(1)') { expect(notice['privacy_urls']).to eq({}) }
  end

  it 'goes by the name under the chat: the installation\'s, or the product\'s where it still has Chatwoot\'s' do
    name_installation('Acme </script> "Support"')
    expect([notice['handled_by'], name_of_the_mark]).to eq(['Acme </script> "Support"'] * 2)
    expect(response.body).not_to include('Acme </script>')

    ['Chatwoot', ''].each do |name|
      name_installation(name)
      expect([notice['handled_by'], name_of_the_mark]).to eq(%w[Inclamo Inclamo])
    end
  end

  it 'is there for a website account with a site too, and for no other account' do
    expect(notice(of: account_with_site.inboxes.sole)).to include('handled_by' => 'Inclamo')
    expect(notice(of: create(:channel_widget).inbox)).to be_nil
  end
end
