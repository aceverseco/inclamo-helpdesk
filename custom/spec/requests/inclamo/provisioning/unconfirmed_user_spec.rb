# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/entry_requests')

# The app names an email Shopify verified, and the helpdesk has a user with it
# who never confirmed it: anybody could have registered that user. What they
# left on it must open nothing of the store's account.
RSpec.describe 'App provisioning: an email registered and never confirmed', type: :request do
  include_context 'with app admin entry'

  let(:email) { 'alex@example.test' }
  let(:strangers_password) { 'Strangers1!' }

  before { GlobalConfig.clear_cache }
  after { GlobalConfig.clear_cache }

  # A registration on Chatwoot's own sign-up page, open for the call, from the
  # time before the installation had the store app's secret: with it that page
  # is closed. With `api_only` the installation has no pages, and the answer is
  # a session and an API key.
  def register(api_only: false)
    with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil, ENABLE_ACCOUNT_SIGNUP: 'true', CW_API_ONLY_SERVER: api_only.to_s do
      post '/api/v1/accounts', as: :json, params: { account_name: 'Not the store', user_full_name: 'Somebody Else', email: email,
                                                    password: strangers_password }
    end
    expect(response).to have_http_status(:ok)
    User.from_email(email).tap { |user| expect(user).not_to be_confirmed }
  end

  def sign_in_with(password)
    post '/auth/sign_in', params: { email: email, password: password }, as: :json
    response
  end

  def conversations_of(account, headers)
    get "/api/v1/accounts/#{account.id}/conversations", headers: headers
    response
  end

  def session_of(answer)
    %w[access-token token-type client expiry uid].index_with { |name| answer.headers[name] }
  end

  def set_password(url, password)
    token = Rack::Utils.parse_query(URI(url).query).fetch('reset_password_token')
    put '/auth/password', params: { reset_password_token: token, password: password, password_confirmation: password }, as: :json
    response
  end

  # A user as a registration leaves one, without the sign-up page.
  def unconfirmed(**attributes)
    create(:user, email: email, name: 'Somebody Else', password: strangers_password, skip_confirmation: false, **attributes)
  end

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  def claims
    Inclamo::ProvisioningEvent.where(outcome: 'user_claimed')
  end

  describe 'what the registration left' do
    it 'is a password that signs nobody in, before and after the merchant comes in from Shopify' do
      register

      provision
      expect(response).to have_http_status(:created)
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)

      ask_entry
      open_entry(entry_url)
      expect(dashboard_session).to be_present
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
    end

    it 'is a session and an API key that read nothing of the store\'s account' do
      register(api_only: true)
      session = session_of(response)
      key = { 'api_access_token' => response.parsed_body.dig('data', 'access_token') }
      [session, key].each do |headers|
        get '/api/v1/profile', headers: headers
        expect(response).to have_http_status(:ok)
      end

      provision
      account = provisioned.account

      expect(conversations_of(account, session)).to have_http_status(:unauthorized)
      expect(conversations_of(account, key)).to have_http_status(:unauthorized)
    end

    it 'is a second factor that asks the merchant nothing' do
      user = register
      user.enable_two_factor!
      user.update!(otp_required_for_login: true)
      provision

      ask_entry
      open_entry(entry_url)

      expect(dashboard_session).to be_present
      expect(user.reload).not_to be_mfa_enabled
    end

    it 'is a letter that no longer moves the user to an email of the stranger\'s' do
      user = register
      user.update_columns(unconfirmed_email: 'stranger@example.test', confirmation_token: 'a-letter')

      provision
      post '/auth/confirmation', params: { confirmation_token: 'a-letter' }, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(user.reload).to have_attributes(email: email, unconfirmed_email: nil)
    end

    it 'is an account the merchant does not see, and which is still there' do
      user = register
      own = user.accounts.sole

      provision

      expect(user.reload.accounts).to contain_exactly(provisioned.account)
      expect(Account.find(own.id)).to have_attributes(name: 'Not the store', status: 'active')
    end
  end

  # The stranger's request was let in with the session or the key that worked
  # then, and by the time it is answered the merchant has the store's account.
  describe 'a request of the stranger under way' do
    let!(:account) { store_account }

    let!(:strangers) do
      register(api_only: true)
      { session: session_of(response), key: { 'api_access_token' => response.parsed_body.dig('data', 'access_token') } }
    end

    # As the app's request does it, which knows nothing of the stranger's.
    def claim_and_place
      asking = Current.user
      Current.user = nil
      user = User.from_email(email)
      Inclamo::Provisioning::Claim.new(user).call
      create(:account_user, user: user, account: account, role: :administrator)
    ensure
      Current.user = asking
    end

    def claimed_during(controller, action)
      allow_any_instance_of(controller).to receive(action).and_wrap_original do |original, *args| # rubocop:disable RSpec/AnyInstance
        claim_and_place
        original.call(*args)
      end
    end

    def expect_withheld(status = :conflict)
      user = User.from_email(email)
      expect(user).to be_confirmed
      expect(response).to have_http_status(status)
      [user.access_token.token, user.pubsub_token, account.name].each { |after| expect(response.body).not_to include(after) }
    end

    {
      'the profile' => [Api::V1::ProfilesController, :show, :get, '/api/v1/profile'],
      'the profile read anew' => [Api::V1::ProfilesController, :avatar, :delete, '/api/v1/profile/avatar'],
      'the session' => [DeviseOverrides::TokenValidationsController, :validate_token, :get, '/auth/validate_token']
    }.each do |what, (controller, action, method, path)|
      it "is not answered with #{what}" do
        claimed_during(controller, action)

        public_send(method, path, headers: strangers[:session])

        expect_withheld
      end
    end

    it 'is not answered to the API key either' do
      claimed_during(Api::V1::ProfilesController, :show)

      get '/api/v1/profile', headers: strangers[:key]

      expect_withheld
    end

    # The key was found, and its user is read after the claim.
    [[:get, '/api/v1/profile'], [:post, '/api/v1/profile/reset_access_token']].each do |method, path|
      it "is not let in by a key that was good a moment before: #{path}" do
        allow(AccessToken).to receive(:find_by).and_wrap_original { |original, *args| original.call(*args).tap { claim_and_place } }

        public_send(method, path, headers: strangers[:key])

        expect_withheld(:unauthorized)
      end
    end

    it 'is not answered with an address to upload a file to' do
      conversation = create(:conversation, account: User.from_email(email).accounts.sole)
      claimed_during(Api::V1::Accounts::Conversations::DirectUploadsController, :create)

      post "/api/v1/accounts/#{conversation.account_id}/conversations/#{conversation.display_id}/direct_uploads",
           params: { blob: { filename: 'a.png', byte_size: 1, checksum: 'abc', content_type: 'image/png' } }, headers: strangers[:session]

      expect_withheld
    end

    it 'is answered as before when nobody was made safe meanwhile' do
      strangers.each_value do |headers|
        get '/api/v1/profile', headers: headers

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include('email' => email, 'confirmed' => false)
      end
    end
  end

  describe 'the ways the store\'s request finds them' do
    let(:own_password) { 'OwnPassword1!' }

    # The merchant has the account, a link that works, and the app's name.
    def expect_claimed(user, outcome)
      expect(response.parsed_body).to include('outcome' => outcome, 'admin_is_member' => true)
      expect(user.reload).to be_confirmed
      expect(user.name).to eq('Alex Example')
      expect(set_password(response.parsed_body.fetch('password_setup_url'), own_password)).to have_http_status(:ok)
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
      expect(sign_in_with(own_password)).to have_http_status(:ok)
      expect(claims.pluck(:user_id, :account_id)).to eq([[user.id, provisioned.account_id]])
    end

    it 'makes them the administrator of a new account' do
      user = unconfirmed

      expect { provision }.to not_change(User, :count).and not_have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(response).to have_http_status(:created)
      expect(user.account_users.pluck(:account_id, :role)).to eq([[provisioned.account_id, 'administrator']])
      expect_claimed(user, 'created')
    end

    it 'finds them among the users of the account there is, and keeps their role' do
      account = store_account
      user = unconfirmed(account: account, role: :agent, inviter: account.administrators.sole)

      expect { provision }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(user.account_users.pluck(:account_id, :role)).to eq([[account.id, 'agent']])
      expect_claimed(user, 'existed')
    end

    it 'restores the account and makes them its administrator' do
      store_account
      remove_app
      user = unconfirmed

      expect { provision }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(user.account_users.pluck(:account_id, :role)).to eq([[provisioned.account_id, 'administrator']])
      expect_claimed(user, 'restored')
    end

    it 'makes an account anew for a store whose account was erased' do
      store_account
      provisioned.update!(state: 'erased', account_id: nil, erased_at: Time.current)
      user = unconfirmed

      expect { provision }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(user.account_users.pluck(:account_id, :role)).to eq([[provisioned.account_id, 'administrator']])
      expect_claimed(user, 'created')
    end

    it 'does not touch one who is no user of the account it finds' do
      store_account
      user = unconfirmed
      before = stored(user)

      provision

      expect(response.parsed_body).to include('outcome' => 'existed', 'admin_is_member' => false)
      expect(response.parsed_body).not_to have_key('password_setup_url')
      expect(stored(user)).to eq(before)
      expect(claims).to be_empty
    end

    it 'takes them out of another account that added them, whom they never answered' do
      other = create(:account, enforce_mfa: true)
      user = unconfirmed(account: other, role: :agent, inviter: create(:user, account: other, role: :administrator))

      provision

      expect(user.reload.account_users.pluck(:account_id, :role)).to eq([[provisioned.account_id, 'administrator']])
      expect(user).not_to be_mfa_enforced
    end

    it 'gives a second store of theirs no link: the first request confirmed them' do
      user = unconfirmed
      provision
      first = response.parsed_body.fetch('password_setup_url')
      provision('second-store.myshopify.com')

      expect(response.parsed_body).to include('outcome' => 'created')
      expect(response.parsed_body).not_to have_key('password_setup_url')
      expect(set_password(first, own_password)).to have_http_status(:ok)
      expect(claims.pluck(:user_id)).to eq([user.id])
    end
  end

  describe 'a request that fails or is refused after all' do
    it 'keeps nothing when the account cannot be made, and does the whole when sent again' do
      user = register
      own = user.accounts.sole
      key = user.access_token.token
      before = stored(user)
      allow(Inclamo::Provisioning::StorefrontChat).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect do
        provision
      rescue ActiveRecord::StatementInvalid
        nil
      end.to not_have_enqueued_job(Agents::DestroyJob).and not_change(Account, :count)

      expect(stored(user)).to eq(before)
      expect(user.reload.accounts).to contain_exactly(own)
      expect(AccessToken.exists?(token: key)).to be(true)
      expect(provisioned).to be_nil
      expect(claims).to be_empty

      allow(Inclamo::Provisioning::StorefrontChat).to receive(:create!).and_call_original
      provision

      expect(response).to have_http_status(:created)
      expect(user.reload).to be_confirmed
      expect(user.accounts).to contain_exactly(provisioned.account)
      expect(claims.count).to eq(1)
    end

    it 'leaves them as they were when the account to restore is full' do
      account = store_account
      remove_app
      account.update!(limits: { 'agents' => 1 })
      user = unconfirmed
      before = stored(user)

      provision

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include('error' => 'user_limit_reached')
      expect(stored(user)).to eq(before)
      expect(claims).to be_empty
    end

    it 'leaves an invited agent as they were when an account of theirs requires two-factor authentication' do
      account = store_account
      user = unconfirmed(account: account, role: :agent, inviter: account.administrators.sole)
      user.update_columns(confirmation_token: 'an-invitation')
      account.update!(enforce_mfa: true)
      before = stored(user)

      ask_entry

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body['error']).to eq('two_factor')
      expect(stored(user)).to eq(before)
      expect(entry_keys).to be_empty
      expect(claims).to be_empty
      expect(outcomes.last).to eq('entry_two_factor')
      post '/auth/confirmation', params: { confirmation_token: 'an-invitation' }, as: :json
      expect(response).to have_http_status(:ok)
      expect(user.reload).to be_confirmed
    end

    it 'does not count two-factor authentication required by an account they leave' do
      account = store_account
      user = unconfirmed(account: account, role: :agent, inviter: account.administrators.sole)
      own = create(:account_user, user: user, account: create(:account), role: :administrator).account
      own.update!(enforce_mfa: true)

      ask_entry

      expect(response).to have_http_status(:ok)
      expect(user.reload.accounts).to contain_exactly(account)
    end
  end

  describe 'an entry' do
    it 'signs in an invited agent whose password somebody set at a registration, and that password no more' do
      account = store_account
      user = register
      create(:account_user, user: user, account: account, role: :agent, inviter: account.administrators.sole)

      expect { ask_entry }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)
      open_entry(entry_url)

      get '/api/v1/profile', headers: dashboard_session
      expect(response.parsed_body).to include('email' => email, 'name' => 'Somebody Else', 'confirmed' => true)
      expect(response.parsed_body['accounts']).to contain_exactly(include('id' => account.id, 'role' => 'agent'))
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
      expect(claims.pluck(:user_id, :account_id)).to eq([[user.id, account.id]])
    end
  end

  describe 'the record and the log' do
    it 'tell of the claim beside the request, once, with the accounts left by number and nothing personal' do
      user = register
      own = user.accounts.sole
      request_id = SecureRandom.uuid
      body = provisioning_body
      link = nil

      text = logged do
        link = provision(body: body, request_id: request_id).parsed_body.fetch('password_setup_url')
        provision(body: body, request_id: request_id)
        ask_entry
      end

      expect(outcomes).to eq(%w[user_claimed created created entry_given])
      expect(claims.sole).to have_attributes(shop_domain: ProvisioningRequests::STORE, request_id: request_id, user_id: user.id,
                                             account_id: provisioned.account_id)
      lines = text.lines.grep(/made safe/)
      expect(lines.size).to eq(1)
      expect(lines.first).to include("unconfirmed user #{user.id} made safe for account #{provisioned.account_id}, accounts left: #{own.id}")

      recorded = Inclamo::ProvisioningEvent.all.flat_map { |event| event.attributes.values }.join(' ')
      token = Rack::Utils.parse_query(URI(link).query).fetch('reset_password_token')
      [email, 'Alex Example', 'Somebody Else', strangers_password, user.reload.access_token.token, token].each do |personal|
        expect(recorded).not_to include(personal)
        expect(text).not_to include(personal)
      end
    end

    it 'say nothing of a claim for a new person and for a confirmed one' do
      text = logged do
        provision
        provision('second-store.myshopify.com')
        ask_entry
      end

      expect(claims).to be_empty
      expect(text).not_to include('made safe')
    end
  end
end
