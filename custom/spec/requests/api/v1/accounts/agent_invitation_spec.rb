# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# On a hosted installation anybody can have an account and add whom they like to
# it (Chatwoot's Api::V1::Accounts::AgentsController). What an account decides
# for its members must reach nobody who did not say yes to it
# (Inclamo::Invitation, capability account-invitation).
RSpec.describe 'Adding a person who is a user already', type: :request do
  include_context 'with invitations'

  # The merchant of a store, who has a user and an account; and somebody who
  # made an account for themselves.
  let(:store) { store_account }
  let(:merchant) { store.administrators.sole }
  let(:own) { self_made_account('mallory@example.test') }
  let(:mallory) { own.administrators.sole }

  before { GlobalConfig.clear_cache }
  after { GlobalConfig.clear_cache }

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  describe 'by the administrator of a self-made account' do
    it 'keeps the person out of the account and of what it asks of its members' do
      before = stored(merchant)
      add_agent(own, merchant.email)
      own.update!(enforce_mfa: true)

      expect(member?(own, merchant)).to be(false)
      expect(merchant.reload).not_to be_mfa_enforced
      expect(stored(merchant)).to eq(before)
      ask_entry(staff: { email: merchant.email })
      expect(response).to have_http_status(:ok)
      open_entry(entry_url)
      expect(dashboard_session).to be_present
    end

    it 'cannot rename the person, who is no agent of theirs' do
      add_agent(own, merchant.email)

      expect(change_agent(own, merchant, by: mallory, name: 'Call +1 555 0100')).to have_http_status(:not_found)
      expect(merchant.reload.name).to eq('Store Owner')
    end

    it 'is told that a letter was sent, and nothing of the person' do
      expect(add_agent(own, merchant.email)).to have_http_status(:accepted)

      expect(response.parsed_body).to eq('invitation' => 'sent', 'message' => InvitationRequests::SENT)
      expect(response.body).not_to include('Store Owner', merchant.id.to_s)
      get "/api/v1/accounts/#{own.id}/agents", headers: mallory.create_new_auth_token
      expect(response.parsed_body.pluck('email')).to eq(['mallory@example.test'])
    end

    it 'adds none of several at once, and the person new to the helpdesk as before' do
      other = member(store, 'sam@example.test')

      expect(add_agents(own, [merchant.email, 'new@example.test', other.email])).to have_http_status(:ok)

      expect(own.users.pluck(:email)).to contain_exactly('mallory@example.test', 'new@example.test')
      send_invitations
      expect([merchant.email, other.email].map { |email| letters(email).size }).to eq([1, 1])
      expect(letters('new@example.test')).to be_empty
    end
  end

  describe 'who is added at once still' do
    it 'is a person new to the helpdesk, with Chatwoot\'s own invitation' do
      expect(add_agent(own, 'new@example.test')).to have_http_status(:ok)

      expect(response.parsed_body).to include('email' => 'new@example.test', 'confirmed' => false)
      expect(own.users.pluck(:email)).to include('new@example.test')
      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
    end

    it 'is a person who never confirmed the e-mail' do
      create(:user, email: 'pending@example.test', skip_confirmation: false)

      expect(add_agent(own, 'pending@example.test')).to have_http_status(:ok)
      expect(response.parsed_body).to include('confirmed' => false)
      expect(own.users.pluck(:email)).to include('pending@example.test')
    end

    it 'is everybody on an installation without the store app' do
      sam = member(create(:account), 'sam@example.test')
      account = create(:account)
      admin = member(account, 'admin@example.test', role: :administrator)

      with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil do
        expect(add_agent(account, sam.email, by: admin)).to have_http_status(:ok)
        expect(change_agent(account, sam, by: admin, name: 'Another Name')).to have_http_status(:ok)
      end

      expect(member?(account, sam)).to be(true)
      expect(sam.reload.name).to eq('Another Name')
      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
    end

    it 'is the person the store app names, whose e-mail Shopify verified' do
      sam = member(create(:account), 'sam@example.test')

      provision('second-store.myshopify.com', admin: { email: sam.email, name: 'Sam' })

      expect(response).to have_http_status(:created)
      expect(member?(provisioned('second-store.myshopify.com').account, sam)).to be(true)
    end
  end

  describe 'what refuses it' do
    it 'is a person who is in the account already, as before' do
      sam = member(own, 'sam@example.test')

      expect(add_agent(own, sam.email)).to have_http_status(:unprocessable_entity)
      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
      expect(invitation_keys).to be_empty
    end

    it 'is a full account, with the words of its limit' do
      merchant
      Inclamo::UserLimit.write!(own, 1)

      expect(add_agent(own, merchant.email)).to have_http_status(:payment_required)
      expect(invitation_keys).to be_empty
    end

    it 'is an account that has sent its letters of the day, one by one and among several' do
      merchant
      with_modified_env INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '1' do
        add_agent(own, 'new@example.test')

        expect(add_agent(own, merchant.email)).to have_http_status(:too_many_requests)
        expect(response.parsed_body).to eq('error' => 'The daily email limit for this account has been reached')
        expect(add_agents(own, [merchant.email])).to have_http_status(:too_many_requests)
      end

      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
      expect(invitation_keys).to be_empty
    end
  end

  it 'takes one letter of the account\'s each time a person is added, and none for one that is sent again' do
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::OpenTimeout) # rubocop:disable RSpec/AnyInstance
    expect { 2.times { add_agent(own, merchant.email) } }.to change(own, :emails_sent_today).by(2)

    expect { 2.times { send_invitations } }.not_to change(own, :emails_sent_today)
    expect(enqueued_jobs.pluck(:job)).to include(Inclamo::Invitation::LetterJob)
  end

  describe 'the name of a person in two accounts' do
    let(:words) { 'This person is also a user of another account, so only they can change their name. You can change their role and status.' }

    before { create(:account_user, account: own, user: merchant, role: :agent) }

    it 'is changed by no administrator, and nothing else of that change is made' do
      expect(change_agent(own, merchant, by: mallory, name: 'Call +1 555 0100', role: 'administrator')).to have_http_status(:unprocessable_entity)

      expect(response.parsed_body).to eq('error' => words)
      expect(merchant.reload.name).to eq('Store Owner')
      expect(own.account_users.find_by(user: merchant)).to be_agent
    end

    it 'stays, while the role and the availability change' do
      expect(change_agent(own, merchant, by: mallory, name: 'Store Owner', role: 'administrator', availability: 'busy')).to have_http_status(:ok)
      expect(own.account_users.find_by(user: merchant)).to have_attributes(role: 'administrator', availability: 'busy')

      expect(change_agent(own, merchant, by: mallory, role: 'agent')).to have_http_status(:ok)
      expect(own.account_users.find_by(user: merchant)).to be_agent
    end

    it 'is changed by the person, also on the page of the agents' do
      expect(change_agent(store, merchant, by: merchant, name: 'Olga Owner')).to have_http_status(:ok)
      expect(merchant.reload.name).to eq('Olga Owner')

      put '/api/v1/profile', params: { profile: { name: 'Olga O.' } }, headers: merchant.create_new_auth_token, as: :json
      expect(merchant.reload.name).to eq('Olga O.')
    end

    it 'is refused in the account\'s language' do
      own.update!(locale: 'uk')

      change_agent(own, merchant, by: mallory, name: 'Another Name')
      expect(response.parsed_body['error']).to eq(I18n.t('inclamo.invitation.name_is_theirs', locale: :uk))
      expect(response.parsed_body['error']).to match(/\p{Cyrillic}/)
    end
  end

  it 'lets an administrator rename a person who has no other account' do
    sam = member(own, 'sam@example.test')

    expect(change_agent(own, sam, by: mallory, name: 'Sam Smith')).to have_http_status(:ok)
    expect(sam.reload.name).to eq('Sam Smith')
  end
end
