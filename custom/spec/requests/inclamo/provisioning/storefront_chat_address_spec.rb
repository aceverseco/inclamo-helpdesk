# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')

# The address the app's request names, for an inbox that exists. The rule
# itself is in storefront_address_spec.rb.
RSpec.describe 'App storefront chat: the storefront inbox carries the store\'s real address', type: :request do
  include_context 'with app provisioning'

  let(:shopify) { "https://#{ProvisioningRequests::STORE}" }
  let(:inbox) { storefront_inbox }
  let(:last_outcome) { Inclamo::ProvisioningEvent.order(:id).last.outcome }

  before { provision }

  def address
    inbox.channel.reload.website_url
  end

  it 'gives a new store\'s inbox its own domain, and answers byte for byte as for an inbox that existed' do
    ask_for_chat
    existed = response.body

    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq(existed)
    expect(address).to eq('https://maple.example')
    expect(provisioned.storefront_url).to eq('https://maple.example')
    expect(last_outcome).to eq('chat_address_changed')
  end

  it 'follows the store to another domain and back to its Shopify address, with the same token' do
    token = inbox.channel.website_token

    ['https://maple.example', 'https://maple.example.org', shopify].each do |named|
      ask_for_chat(with: { storefront_url: named })
      expect(address).to eq(named)
      expect(response.parsed_body).to include('outcome' => 'existed', 'website_token' => token)
    end
  end

  it 'leaves name, look, greeting, hours, members, token and allowed domains as they are' do
    inbox.update!(name: 'The workshop', greeting_enabled: true, greeting_message: 'Hello', working_hours_enabled: true)
    inbox.channel.update!(widget_color: '#0f766e', welcome_title: 'Hi', allowed_domains: 'maple.example')
    inbox.add_members([create(:user, account: provisioned.account, role: :agent).id])
    state = lambda do
      [inbox.reload.attributes, inbox.channel.reload.attributes.except('website_url', 'updated_at'), inbox.members.ids.sort,
       inbox.working_hours.order(:id).map(&:attributes)]
    end
    before = state.call

    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    expect(address).to eq('https://maple.example')
    expect(state.call).to eq(before)
  end

  it 'keeps the address the team set, and records the request as one for an inbox that existed' do
    inbox.channel.update!(website_url: 'https://workshop.example')

    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    expect(response.parsed_body['outcome']).to eq('existed')
    expect(address).to eq('https://workshop.example')
    expect(last_outcome).to eq('chat_existed')
  end

  it 'changes nothing for a request without an address, or with one that does not read' do
    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    [{}, { storefront_url: nil }, { storefront_url: 'http://other.example' }, { storefront_url: 'other.example' }].each do |with|
      ask_for_chat(with: with)
      expect(address).to eq('https://maple.example')
      expect(provisioned.storefront_url).to eq('https://maple.example')
    end
    expect(last_outcome).to eq('chat_refused')
  end

  it 'changes nothing for a suspended account' do
    remove_app

    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    expect(response).to have_http_status(:conflict)
    expect(address).to eq(shopify)
    expect(provisioned.storefront_url).to be_nil
  end

  # The daily erasure holds the store's row; the request read it before that.
  it 'answers that there is no account when the erasure of the store began meanwhile' do
    allow(Inclamo::ProvisionedAccount).to receive(:for_store).and_wrap_original do |original, domain|
      original.call(domain).tap do |row|
        row.account
        Inclamo::ProvisionedAccount.find(row.id).update!(state: 'erasing', account: nil, storefront_inbox: nil)
      end
    end

    ask_for_chat(with: { storefront_url: 'https://maple.example' })

    expect(response).to have_http_status(:not_found)
    expect(response.parsed_body).to eq('error' => 'no_account')
    expect(Inclamo::ProvisionedAccount.find_by(shop_domain: ProvisioningRequests::STORE).storefront_url).to be_nil
  end

  it 'remembers the address an inbox is made with, so the store\'s next domain replaces it' do
    inbox.destroy!
    ask_for_chat(with: { storefront_url: 'https://maple.example' })
    expect(response.parsed_body['outcome']).to eq('created')
    expect(provisioned.storefront_url).to eq('https://maple.example')

    ask_for_chat(with: { storefront_url: 'https://maple.example.org' })

    expect(storefront_inbox.channel.website_url).to eq('https://maple.example.org')
  end

  # An open settings page sends the address it has with every save.
  it 'tells the account\'s dashboards once the new address is committed' do
    account = provisioned.account
    account.update_cache_key('inbox')
    before = account.cache_keys[:inbox]

    travel 1.minute do
      ask_for_chat
      expect(account.cache_keys[:inbox]).to eq(before)
      ask_for_chat(with: { storefront_url: 'https://maple.example' })
      expect(account.cache_keys[:inbox]).not_to eq(before)
    end
  end

  it 'records a repeated request with the outcome it was given' do
    request_id = SecureRandom.uuid
    2.times { ask_for_chat(request_id: request_id, with: { storefront_url: 'https://maple.example' }) }

    expect(Inclamo::ProvisioningEvent.where(request_id: request_id).pluck(:outcome)).to eq(%w[chat_address_changed chat_address_changed])
  end
end
