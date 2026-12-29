# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/entry_requests')
require Rails.root.join('custom/spec/support/erasure_requests')

# `password_setup` false in the store's `PUT`: the app states something of the
# account the store has, such as its user limit, and shows the answer to
# nobody. The person it names keeps the way in they have, whatever it is.
RSpec.describe 'App provisioning: a request that sets up no password', type: :request do
  include_context 'with app admin entry'
  include ErasureRequests

  let(:email) { 'alex@example.test' }
  let(:password) { 'OwnPassword1!' }
  let(:address) { 'https://app.example.test/inclamo/store-access' }

  def state_only(**top)
    provision(body: provisioning_body(contract: 2, password_setup: false, **top))
  end

  def set_password(url, password)
    token = Rack::Utils.parse_query(URI(url).query).fetch('reset_password_token')
    put '/auth/password', params: { reset_password_token: token, password: password, password_confirmation: password }, as: :json
    response
  end

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  def expect_refused(code)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body).to include('error' => code, 'message' => be_present)
    expect(outcomes.last).to eq('refused')
  end

  describe 'a store that uses its account' do
    it 'keeps what the app states of the account, gives no link and leaves the one the person has' do
      link = provision.parsed_body.fetch('password_setup_url')
      user = User.from_email(email)
      before = stored(user)

      expect { state_only(userLimit: 5, store_access_url: address) }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      account = provisioned.account
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        'contract' => 2, 'account_id' => account.id, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL,
        'state' => 'active', 'outcome' => 'existed', 'created_at' => account.created_at.utc.iso8601, 'admin_is_member' => true
      )
      expect(account.limits['agents']).to eq(5)
      expect(provisioned.store_access_url).to eq(address)
      expect(stored(user)).to eq(before)
      expect(set_password(link, password)).to have_http_status(:ok)
    end

    it 'leaves an invited person who has not confirmed the email as they are, and their invitation opens' do
      account = store_account
      invited = create(:user, email: email, skip_confirmation: false, account: account, role: :agent, inviter: account.administrators.sole)
      invited.update!(confirmation_token: 'an-invitation')
      before = stored(invited)
      key = invited.access_token.token

      state_only(userLimit: 5)

      expect(response.parsed_body).to include('outcome' => 'existed', 'admin_is_member' => true)
      expect(response.parsed_body).not_to have_key('password_setup_url')
      expect(stored(invited)).to eq(before)
      expect(AccessToken.find_by(owner: invited).token).to eq(key)
      expect(outcomes).to eq(%w[created existed])
      post '/auth/confirmation', params: { confirmation_token: 'an-invitation' }, as: :json
      expect(response).to have_http_status(:ok)
    end

    it 'says that a person is no user of the account, and makes, adds and touches nobody' do
      store_account
      known = create(:user, email: email, skip_confirmation: false)
      before = stored(known)

      [email, 'sam@example.test'].each do |named|
        expect { state_only(userLimit: 5, admin: { email: named }) }.to not_change(User, :count).and not_change(AccountUser, :count)
        expect(response.parsed_body).to include('outcome' => 'existed', 'admin_is_member' => false)
        expect(response.parsed_body).not_to have_key('password_setup_url')
      end

      expect(stored(known)).to eq(before)
      expect(provisioned.account.limits['agents']).to eq(5)
    end

    it 'keeps the limit of an account the operator suspended while the app is installed, and leaves its user as they are' do
      store_account.update!(status: :suspended)
      owner = provisioned.account.administrators.sole
      before = stored(owner)

      state_only(userLimit: 5, admin: { email: owner.email })

      expect(response.parsed_body).to include('outcome' => 'existed', 'state' => 'suspended', 'admin_is_member' => true)
      expect(response.parsed_body).not_to have_key('password_setup_url')
      expect(stored(owner)).to eq(before)
      expect(provisioned.account).to have_attributes(status: 'suspended', limits: include('agents' => 5))
    end

    it 'gives a new link when it says true, as when it says nothing' do
      first = provision.parsed_body.fetch('password_setup_url')

      provision(body: provisioning_body(contract: 2, password_setup: true))

      expect(response.parsed_body).to include('outcome' => 'existed', 'admin_is_member' => true)
      fresh = response.parsed_body.fetch('password_setup_url')
      expect(set_password(first, password)).to have_http_status(:unprocessable_entity)
      expect(set_password(fresh, password)).to have_http_status(:ok)
    end
  end

  # An account made or restored is given to the person named, and nothing is
  # given to anybody here.
  describe 'a store that uses no account' do
    it 'is refused when the store never had one: none is made, and the person is not made safe' do
      known = create(:user, email: email, skip_confirmation: false)
      before = stored(known)

      expect { state_only(userLimit: 5) }
        .to not_change(Account, :count).and not_change(AccountUser, :count).and not_change(Inclamo::ProvisionedAccount, :count)

      expect_refused('no_account')
      expect(stored(known)).to eq(before)

      provision(body: provisioning_body(contract: 2, password_setup: true, userLimit: 5))
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to have_key('password_setup_url')
    end

    it 'is refused while the account is being erased and once it was: none is made anew' do
      store_account

      %w[erasing erased].each do |state|
        provisioned.update!(state: state, account_id: nil)
        expect { state_only(userLimit: 5) }.not_to change(Account, :count)
        expect_refused('no_account')
        expect(provisioned).to have_attributes(state: state, account_id: nil)
      end
    end

    it 'is refused when the app was removed, whoever is named: the account stays suspended and its erasure scheduled' do
      suspended_store
      ask_erasure
      row = provisioned
      before = stored(User.from_email(email))
      expect(row).to have_attributes(state: 'suspended', erase_after: be_present)

      [email, 'sam@example.test'].each do |named|
        expect { state_only(userLimit: 5, store_access_url: address, admin: { email: named }) }
          .to not_change(User, :count).and not_change(AccountUser, :count)
        expect_refused('account_suspended')
      end

      expect(provisioned.attributes).to eq(row.attributes)
      expect(provisioned.account).to be_suspended
      expect(provisioned.account.limits).not_to have_key('agents')
      expect(store_record.state).to eq('scheduled')
      expect(stored(User.from_email(email))).to eq(before)
    end
  end

  describe 'a request sent again' do
    let(:stating) { provisioning_body(contract: 2, userLimit: 5, password_setup: false) }

    it 'has the same answer without a link, from the stored one and once that is gone' do
      link = provision.parsed_body.fetch('password_setup_url')
      request_id = SecureRandom.uuid
      answer = provision(body: stating, request_id: request_id).parsed_body
      expect(answer).to include('outcome' => 'existed')
      expect(answer).not_to have_key('password_setup_url')

      expect(provision(body: stating, request_id: request_id).parsed_body).to eq(answer)
      Redis::Alfred.delete(Inclamo::Provisioning::RequestStore.key(request_id))
      expect(provision(body: stating, request_id: request_id).parsed_body).to eq(answer)

      expect(set_password(link, password)).to have_http_status(:ok)
    end

    it 'leaves the stored answer of the request that gave the link, and is no repetition of that one' do
      request_id = SecureRandom.uuid
      body = provisioning_body
      link = provision(body: body, request_id: request_id).parsed_body.fetch('password_setup_url')

      provision(body: stating)
      expect(provision(body: body, request_id: request_id).parsed_body['password_setup_url']).to eq(link)

      provision(body: body.merge(password_setup: false), request_id: request_id)
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body).to eq('error' => 'request_id_reused')
      expect(set_password(link, password)).to have_http_status(:ok)
    end
  end

  it 'is refused when it is neither true nor false, and changes nothing of the account or the person' do
    link = provision.parsed_body.fetch('password_setup_url')

    [nil, 'false', 'true', 0, 1, [], {}].each do |value|
      provision(body: provisioning_body(contract: 2, userLimit: 5, password_setup: value))
      expect(response).to have_http_status(:unprocessable_entity), "#{value.inspect} was taken"
      expect_refused('password_setup_invalid')
    end

    expect(provisioned.account.limits).not_to have_key('agents')
    expect(set_password(link, password)).to have_http_status(:ok)
  end
end
