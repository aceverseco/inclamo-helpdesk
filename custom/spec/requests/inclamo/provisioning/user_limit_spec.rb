# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')
require Rails.root.join('custom/spec/support/erasure_requests')

RSpec.describe 'App provisioning: the account\'s user limit', type: :request do
  include_context 'with app provisioning'
  include ErasureRequests

  def put_store(domain = ProvisioningRequests::STORE, admin: {}, **top)
    provision(domain, body: provisioning_body(domain, admin: admin, contract: 2, **top))
  end

  def stored_limit(domain = ProvisioningRequests::STORE)
    provisioned(domain).account.reload.limits['agents']
  end

  def add_agents(account, count)
    count.times { create(:user, account: account, role: :agent) }
  end

  describe 'the store\'s PUT' do
    it 'keeps the limit the app states for a new account, and Chatwoot\'s check reads it' do
      put_store(userLimit: 5)

      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to include('contract' => 2, 'outcome' => 'created', 'admin_is_member' => true)
      expect(stored_limit).to eq(5)
      expect(provisioned.account.usage_limits[:agents]).to eq(5)
      expect(provisioned.account.account_users.count).to eq(1)
    end

    it 'gives a new account no limit when the app states null or states nothing' do
      put_store(userLimit: nil)
      expect(response).to have_http_status(:created)
      expect(provisioned.account.reload.limits).not_to have_key('agents')

      put_store('second-store.myshopify.com')
      expect(response).to have_http_status(:created)
      expect(provisioned('second-store.myshopify.com').account.reload.limits).not_to have_key('agents')
      expect(provisioned('second-store.myshopify.com').account.usage_limits[:agents]).to eq(ChatwootApp.max_limit)
    end

    it 'changes the limit on every later PUT that states it, and leaves it when one does not' do
      put_store(userLimit: 5)

      put_store
      expect(response.parsed_body['outcome']).to eq('existed')
      expect(stored_limit).to eq(5)

      provision(body: provisioning_body(contract: 1))
      expect(response).to have_http_status(:ok)
      expect(stored_limit).to eq(5)

      put_store(userLimit: nil)
      expect(response.parsed_body['outcome']).to eq('existed')
      expect(provisioned.account.reload.limits).not_to have_key('agents')

      put_store(userLimit: 5)
      expect(stored_limit).to eq(5)
    end

    it 'keeps the other limits an account has' do
      put_store
      provisioned.account.update!(limits: { 'inboxes' => 3 })

      put_store(userLimit: 5)
      expect(provisioned.account.reload.limits).to eq('inboxes' => 3, 'agents' => 5)

      put_store(userLimit: nil)
      expect(provisioned.account.reload.limits).to eq('inboxes' => 3)
    end

    it 'refuses a limit that is not a whole number from 1 to 1000, and creates or changes nothing' do
      [0, -1, 1001, 5.5, '5', true, [5], { 'users' => 5 }].each do |value|
        expect { put_store(userLimit: value) }.to not_change(Account, :count).and not_change(User, :count)
        expect(response).to have_http_status(:unprocessable_entity), "#{value.inspect} was taken"
        expect(response.parsed_body).to include('error' => 'user_limit_invalid')
      end

      put_store(userLimit: 1000)
      expect(response).to have_http_status(:created)
      put_store(userLimit: 7)
      put_store(userLimit: 0)
      expect(response.parsed_body).to include('error' => 'user_limit_invalid')
      expect(stored_limit).to eq(7)
      expect(Inclamo::ProvisioningEvent.where(outcome: 'refused').count).to eq(9)
    end

    it 'removes nobody from an account that already has more users than the limit it is given' do
      put_store
      account = provisioned.account
      add_agents(account, 6)

      expect { put_store(userLimit: 5) }.not_to change(AccountUser, :count)
      expect(response.parsed_body['outcome']).to eq('existed')
      expect(account.account_users.count).to eq(7)
      expect(stored_limit).to eq(5)
    end
  end

  describe 'the store installs the app again' do
    let(:account) { provisioned.account }

    before do
      put_store(userLimit: 5)
      User.from_email('alex@example.test').update_columns(sign_in_count: 1)
    end

    it 'refuses a sixth user: a person new to a full account restores nothing' do
      add_agents(account, 4)
      remove_app

      expect { put_store(userLimit: 5, admin: { email: 'sam@example.test' }) }
        .to not_change(AccountUser, :count).and not_change(User, :count)

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include('error' => 'user_limit_reached')
      expect(account.reload.status).to eq('suspended')
      expect(provisioned.reload.state).to eq('suspended')
      expect(User.from_email('sam@example.test')).to be_nil
      expect(Inclamo::ProvisioningEvent.order(:id).last.outcome).to eq('refused')
    end

    # The refusal changes nothing, so an erasure the app asked for while the
    # store was gone still runs on its date unless a user of the account, or
    # the store on a plan with room, restores the account before then.
    it 'leaves a scheduled erasure in place when it refuses a new person, and a user of the account withdraws it' do
      add_agents(account, 4)
      remove_app
      ask_erasure
      erase_after = provisioned.reload.erase_after
      expect(erase_after).to be_present

      put_store(userLimit: 5, admin: { email: 'sam@example.test' })
      expect(response.parsed_body).to include('error' => 'user_limit_reached')
      expect(provisioned.reload).to have_attributes(state: 'suspended', erase_after: erase_after)
      expect(store_record.state).to eq('scheduled')

      put_store(userLimit: 5)
      expect(response.parsed_body).to include('outcome' => 'restored')
      expect(provisioned.reload).to have_attributes(state: 'active', erase_after: nil)
      expect(store_record.state).to eq('cancelled')
    end

    it 'applies the stored limit to an app that states none, of either version' do
      add_agents(account, 4)
      remove_app
      create(:user, email: 'kim@example.test')

      provision(body: provisioning_body(contract: 1, admin: { email: 'kim@example.test' }))
      expect(response.parsed_body).to include('error' => 'user_limit_reached')

      put_store(admin: { email: 'kim@example.test' })
      expect(response.parsed_body).to include('error' => 'user_limit_reached')
      expect(account.reload.account_users.count).to eq(5)
      expect(account.status).to eq('suspended')
    end

    it 'restores a full account for one of its users and adds nobody' do
      add_agents(account, 4)
      remove_app

      expect { put_store(userLimit: 5) }.not_to change(AccountUser, :count)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('outcome' => 'restored', 'admin_is_member' => true)
      expect(account.reload.status).to eq('active')
    end

    it 'restores a full account and adds the person when the store moved to a plan without a limit' do
      add_agents(account, 4)
      remove_app

      put_store(userLimit: nil, admin: { email: 'sam@example.test' })

      expect(response.parsed_body).to include('outcome' => 'restored', 'admin_is_member' => true)
      expect(account.reload.account_users.count).to eq(6)
      expect(account.limits).not_to have_key('agents')
      expect(account.account_users.find_by(user: User.from_email('sam@example.test'))).to be_administrator
    end

    it 'adds the person as before while the account has room' do
      add_agents(account, 3)
      remove_app

      put_store(userLimit: 5, admin: { email: 'sam@example.test' })

      expect(response.parsed_body).to include('outcome' => 'restored', 'admin_is_member' => true)
      expect(account.reload.account_users.count).to eq(5)
      expect(account.status).to eq('active')
    end
  end
end
