# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# What a visitor's page is told of the help center attached to the chat's inbox
# (Inclamo::HelpCenterDoor::Widget): nothing while it is closed.
RSpec.describe 'A help center attached to the website chat', type: :request do
  include_context 'with app provisioning'
  include SitePages

  let(:account) { account_with_site }
  let(:own) { account.portals.sole }
  let(:inbox) { account.inboxes.sole }
  let(:article) { create(:article, portal: own, account: account, author: account.administrators.first, title: 'Delivery') }

  before do
    # The page is drawn from built assets, which a test environment does not have.
    allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" }
    attach(own, article)
  end

  # As an administrator does on the chat's settings: the help center, and a link
  # to one of its articles among the chat's.
  def attach(portal, linked)
    inbox.update!(portal: portal)
    widget = Inclamo::WebsiteWidget.find_or_initialize_by(inbox: inbox, account: account)
    links = [{ 'id' => 'delivery', 'label' => 'How we deliver', 'enabled' => true, 'kind' => 'article', 'article_id' => linked.id },
             { 'id' => 'shop', 'label' => 'To the shop', 'enabled' => true, 'kind' => 'url', 'url' => 'https://example.com' }]
    widget.update!(settings: Inclamo::WebsiteWidget.defaults('en').merge(widget.settings || {}).merge('links' => links))
  end

  # The chat's page and its configuration, as a browser gets them.
  def page_and_config
    token = { website_token: inbox.channel.website_token }
    [-> { get '/widget', params: token }, -> { post '/api/v1/widget/config', params: token, as: :json }].map do |ask|
      ask.call
      expect(response).to have_http_status(:ok)
      response.body
    end
  end

  # What either of them could name.
  def expect_named(bodies, portal, linked)
    page, config = bodies
    expect(page).to include(portal.slug, "/hc/#{portal.slug}/articles/#{linked.slug}", 'How we deliver')
    expect(config).to include(portal.slug)
  end

  it 'is not named while it is closed, and neither is an article of it' do
    bodies = page_and_config

    bodies.each { |body| ['"slug"', own.slug, article.slug, 'How we deliver'].each { |word| expect(body).not_to include(word) } }
    expect(bodies.first).to include('portal: null', 'To the shop')
    expect(JSON.parse(bodies.last).dig('website_channel_config', 'portal')).to be_nil
    expect(inbox.reload.portal).to eq(own)
  end

  it 'is named once it is open, with the linked article' do
    own.update!(archived: false)

    expect_named(page_and_config, own, article)
  end

  it 'is one of the account itself' do
    other = account_with_site(website_url: 'https://other.example').portals.sole
    person = account.administrators.first
    attached = lambda do |id|
      patch "/api/v1/accounts/#{account.id}/inboxes/#{inbox.id}", params: { portal_id: id }, headers: person.create_new_auth_token, as: :json
      [response.status, response.parsed_body['help_center'], inbox.reload.portal_id]
    end

    answers = [other.id, other.id + 1000].map { |id| attached.call(id) && [response.status, response.body] }

    expect(answers.uniq.sole).to match([422, a_string_including('Portal is invalid')])
    expect(inbox.reload.portal).to eq(own)
    expect(attached.call(nil)).to eq([200, nil, nil])
    expect(attached.call(own.id)).to eq([200, { 'name' => own.name, 'slug' => own.slug }, own.id])
  end

  it 'keeps the chat of an inbox without one, and the answer for an unknown chat' do
    inbox.update!(portal: nil)
    page_and_config

    post '/api/v1/widget/config', params: { website_token: 'no-such-chat' }, as: :json
    expect(response).to have_http_status(:not_found)
    get '/widget', params: { website_token: 'no-such-chat' }
    expect(response).to have_http_status(:not_found)
  end
end
