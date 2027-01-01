# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')

# Which accounts are without a store, by where they came from (capability
# account-without-store).
RSpec.describe Inclamo::WithoutStore, type: :request do
  include_context 'with app provisioning'

  let(:website_account) do
    Inclamo::Provisioning::WebsiteAccountForProvedEmail
      .new(email: 'owner@example.test', website_url: 'https://example.com', language: 'en', made_via: 'operator').call.account
  end

  def without_store?(account)
    described_class.account?(account.id)
  end

  it 'is an account made for a website' do
    expect(without_store?(website_account)).to be(true)
  end

  it 'is not a website account with a store connection, working or broken, and is one again without it' do
    connection = create(:inclamo_shopify_connection, account: website_account)
    expect(without_store?(website_account)).to be(false)

    connection.update!(status: 'broken')
    expect(without_store?(website_account)).to be(false)

    connection.destroy!
    expect(without_store?(website_account)).to be(true)
  end

  it 'is not a website account the operator tied to a store' do
    Inclamo::Provisioning.link!(ProvisioningRequests::STORE, website_account.id)

    expect(without_store?(website_account)).to be(false)
  end

  it 'is not an account the store app made, connected or not' do
    provision
    expect(response).to have_http_status(:success)
    account = provisioned.account
    expect(Inclamo::ShopifyConnection.exists?(account_id: account.id)).to be(false)
    expect(without_store?(account)).to be(false)

    create(:inclamo_shopify_connection, account: account)
    expect(without_store?(account)).to be(false)
  end

  # In the operator's console, and in every self-hosted installation, which has
  # no other way.
  it 'is not an account made by hand, connected or not' do
    account = create(:account)
    expect(without_store?(account)).to be(false)

    create(:inclamo_shopify_connection, account: account)
    expect(without_store?(account)).to be(false)
  end

  it 'is asked about the one account named, and answers no about an account that is not there' do
    website_account

    expect(without_store?(create(:account))).to be(false)
    expect(described_class.account?(0)).to be(false)
  end
end
