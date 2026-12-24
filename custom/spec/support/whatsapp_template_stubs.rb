# frozen_string_literal: true

# A connected WhatsApp Cloud API number, and Meta's place for the message
# templates of its business account, as the specs of the templates see them.
# Every id, name and token is made up.
module WhatsappTemplateStubs
  WABA = '100200300400500'
  TOKEN = 'whatsapp-token-for-specs'
  LISTED = "https://graph.facebook.com/v14.0/#{WABA}/message_templates".freeze
  FIRST_PAGE = "#{LISTED}?limit=100".freeze
  MANAGED = "https://graph.facebook.com/v22.0/#{WABA}/message_templates".freeze

  def create_whatsapp_inbox(account, templates: [], waba: WABA, **config)
    create(:channel_whatsapp, account: account, provider: 'whatsapp_cloud', message_templates: templates, sync_templates: false,
                              validate_provider_config: false).tap do |channel|
      facts = { 'business_account_id' => waba, 'api_key' => TOKEN, **config.stringify_keys }
      channel.update_columns(provider_config: channel.provider_config.merge(facts))
    end.inbox
  end

  # A template as Meta lists it.
  def meta_template(id, name = "template_#{id}", language: 'en', status: 'APPROVED', text: 'Thank you for your order.', **facts)
    { 'id' => id.to_s, 'name' => name, 'language' => language, 'status' => status, 'category' => 'UTILITY', 'parameter_format' => 'POSITIONAL',
      'components' => [{ 'type' => 'BODY', 'text' => text }], **facts.stringify_keys }
  end

  # A page of the list; `next_page` is the cursor of the one after it, and
  # Meta gives the cursor of its last page too.
  def stub_template_list(templates, after: nil, next_page: nil, address: LISTED, **query)
    query = { limit: 100, **query, after: after }.compact
    paging = { cursors: { after: next_page || 'LAST' }, next: ("#{address}?limit=100&after=#{next_page}" if next_page) }.compact
    stub_request(:get, address).with(query: query, headers: { 'Authorization' => "Bearer #{TOKEN}" })
                               .to_return(status: 200, body: { data: templates, paging: paging }.to_json)
  end

  def template_error(code, words: nil, **facts)
    error = { message: '(#100) Invalid parameter', type: 'OAuthException', code: code, error_user_msg: words, fbtrace_id: 'TRACE', **facts }
    { error: error.compact }.to_json
  end
end

RSpec.configure { |config| config.include WhatsappTemplateStubs }
