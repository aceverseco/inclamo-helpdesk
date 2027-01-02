# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_accounts_not_migrated')

RSpec.describe 'Inclamo overlay status', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:path) { "/api/v1/accounts/#{account.id}/inclamo/status" }

  it 'refuses a request without authentication' do
    get path

    expect(response).to have_http_status(:unauthorized)
  end

  it 'tells a member of the account which versions run' do
    get path, headers: agent.create_new_auth_token, as: :json

    expect(response).to have_http_status(:success)
    expect(response.parsed_body).to eq(
      'overlay_version' => Inclamo::Overlay.version,
      'chatwoot_version' => Inclamo::Overlay.chatwoot_version,
      'migrations_pending' => false,
      'meta_comments' => false,
      'without_store' => false,
      'website_account' => false,
      'marketplace_public_texts' => false
    )
    expect(Inclamo::Overlay.chatwoot_version).to eq("v#{Chatwoot.config[:version]}")
  end

  it 'says whether the installation offers comments to this account' do
    offered = ["#{account.id}0", account.id.to_s, '*'].map do |accounts|
      with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: accounts) { get path, headers: agent.create_new_auth_token, as: :json }
      response.parsed_body['meta_comments']
    end

    expect(offered).to eq([false, true, true])
  end

  it 'says of a website account that it has no store, until it gets one, and that it is one of a website also then' do
    Inclamo::WebsiteAccount.create!(account: account, made_via: 'operator', language: 'en')
    get path, headers: agent.create_new_auth_token, as: :json
    expect(response.parsed_body).to include('website_account' => true, 'without_store' => true)

    create(:inclamo_shopify_connection, account: account)
    get path, headers: agent.create_new_auth_token, as: :json
    expect(response.parsed_body).to include('website_account' => true, 'without_store' => false)
  end

  context 'when the new image runs before its migrations' do
    include_context 'without the table of website accounts'

    it 'answers, says that they are pending, and says of no account that it has no store' do
      get path, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      expect(response.parsed_body).to include('migrations_pending' => true, 'without_store' => false, 'website_account' => false)
    end
  end

  it 'does not answer a user of another account' do
    outsider = create(:user, account: create(:account), role: :administrator)

    get path, headers: outsider.create_new_auth_token, as: :json

    expect(response).to have_http_status(:unauthorized)
  end

  it 'leaves the extension hook of Chatwoot working without an Enterprise edition' do
    expect(ChatwootApp.extensions).to eq(%w[enterprise custom])
    expect { Class.new { prepend_mod_with('NoSuchExtension') } }.not_to raise_error
  end
end
