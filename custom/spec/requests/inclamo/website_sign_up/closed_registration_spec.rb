# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')

# Chatwoot's own registration, with its setting turned on in the super-admin
# console: closed on a hosted installation by every address it has, and
# Chatwoot's on any other.
RSpec.describe 'Chatwoot\'s own registration', type: :request do
  let(:email) { 'sam@example.test' }
  let(:password) { 'Password1!' }
  let(:pending) { 'a' * 32 }

  before do
    InstallationConfig.where(name: 'ENABLE_ACCOUNT_SIGNUP').delete_all
    InstallationConfig.create!(name: 'ENABLE_ACCOUNT_SIGNUP', value: true, locked: false)
    GlobalConfig.clear_cache
    allow(Resolv::DNS).to receive(:open).and_return([])
    allow(Avatar::AvatarFromUrlJob).to receive(:perform_later)
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:google_oauth2] =
      OmniAuth::AuthHash.new(provider: 'google', uid: '1', info: { name: 'Sam Example', email: email, image: 'https://example.test/sam.jpg' })
  end

  after do
    InstallationConfig.where(name: 'ENABLE_ACCOUNT_SIGNUP').delete_all
    GlobalConfig.clear_cache
    OmniAuth.config.mock_auth.delete(:google_oauth2)
    OmniAuth.config.test_mode = false
  end

  def on(installation, &)
    secret = { hosted: ProvisioningRequests::SECRET, own: nil }.fetch(installation)
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: secret, FRONTEND_URL: 'http://www.example.com', &)
  end

  def register(version, **more)
    post "/api/#{version}/accounts", params: { account_name: 'Example', user_full_name: 'Sam Example', email: email, password: password }.merge(more),
                                     as: :json
    response
  end

  def register_with_the_library(**changed)
    post '/auth', params: { email: email, password: password, password_confirmation: password, confirm_success_url: 'http://www.example.com' }
      .merge(changed), as: :json
    [response.status, response.media_type]
  end

  def come_from_google(**params)
    get '/omniauth/google_oauth2/callback', params: params
    follow_redirect!
    response
  end

  # A pending installation of Chatwoot's own Shopify app, which opens the
  # registration of an installation that is closed otherwise.
  def with_pending_installation
    allow(Shopify::FeatureGate).to receive(:enabled?).and_return(true)
    allow(Shopify::PendingInstallation).to receive(:pending?).and_return(false)
    allow(Shopify::PendingInstallation).to receive(:pending?).with(token: pending).and_return(true)
    user = create(:user, email: 'pending@example.test')
    allow(Shopify::SignupService).to receive(:new).and_return(instance_double(Shopify::SignupService, perform: [user, create(:account)]))
  end

  describe 'on a hosted installation' do
    %w[v1 v2].each do |version|
      it "makes nobody and nothing by /api/#{version}/accounts, which is an unknown address" do
        on(:hosted) { expect { register(version) }.to not_change(User, :count).and not_change(Account, :count) }

        expect(response).to have_http_status(:not_found)
        expect(User.from_email(email)).to be_nil
      end
    end

    it 'has no address for the sign-in library\'s own registration, whoever\'s e-mail it is given' do
      create(:user, email: 'known@example.test')
      answers = on(:hosted) do
        [email, 'known@example.test', nil].map { |one| register_with_the_library(email: one) }
      end

      post '/no/such/address', as: :json
      expect(answers.uniq).to eq([[404, response.media_type]])
      expect(User.pluck(:email)).to eq(['known@example.test'])
    end

    it 'makes nobody and nothing by Chatwoot\'s way through Google, which says there is no account' do
      on(:hosted) { expect { come_from_google }.to not_change(User, :count).and not_change(Account, :count) }

      expect(response).to redirect_to('http://www.example.com/app/login?error=no-account-found')
    end

    it 'is not opened by a pending installation of Chatwoot\'s Shopify app' do
      with_pending_installation

      on(:hosted) do
        expect(register('v1', shopify_pending_install_token: pending)).to have_http_status(:not_found)
        come_from_google(state: "settings/integrations/shopify?shopify_pending_install=#{pending}")
        expect(response).to redirect_to('http://www.example.com/app/login?error=no-account-found')
      end

      expect(Shopify::SignupService).not_to have_received(:new)
    end

    it 'is closed for a person who is signed in and would add an account too' do
      user = create(:user, account: create(:account), role: :administrator)

      on(:hosted) do
        expect { post '/api/v1/accounts', params: { account_name: 'Another' }, headers: user.create_new_auth_token, as: :json }
          .not_to change(Account, :count)
      end

      expect(response).to have_http_status(:not_found)
    end

    # INCLAMO_HOSTED is for the profile page (Inclamo::ChangedAddress).
    it 'is not offered by the login page' do
      controller = DashboardController.new

      on(:hosted) { controller.send(:set_global_config) }
      expect(controller.instance_variable_get(:@global_config)).to include('ENABLE_ACCOUNT_SIGNUP' => false, 'INCLAMO_HOSTED' => true)
      on(:own) { controller.send(:set_global_config) }
      expect(controller.instance_variable_get(:@global_config)).to include('ENABLE_ACCOUNT_SIGNUP' => true, 'INCLAMO_HOSTED' => false)
    end

    it 'leaves the setting itself as it is stored' do
      on(:hosted) { register('v1') }

      expect(InstallationConfig.find_by(name: 'ENABLE_ACCOUNT_SIGNUP').value).to be(true)
    end
  end

  describe 'on an installation of one\'s own' do
    %w[v1 v2].each do |version|
      it "makes them by /api/#{version}/accounts, as Chatwoot does" do
        account = create(:account)
        builder = instance_double(AccountBuilder, perform: [create(:user, account: account), account])
        allow(AccountBuilder).to receive(:new).and_return(builder)

        on(:own) { register(version) }

        expect(response).to have_http_status(:ok)
        expect(AccountBuilder).to have_received(:new).with(hash_including(email: email)).once
      end
    end

    # With nothing in it: once it is given an address, the library changes how
    # the user model works, for the examples after this one too.
    it 'has the address of the sign-in library\'s own registration' do
      on(:own) { post '/auth', as: :json }

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['errors']).to eq([I18n.t('errors.messages.validate_sign_up_params')])
    end

    # Chatwoot gives its builder no password on this way, which the builder does
    # not take (v4.19.1), so the builder is played here.
    it 'makes them by Chatwoot\'s way through Google' do
      allow(AccountBuilder).to receive(:new) do |given|
        account = create(:account)
        instance_double(AccountBuilder, perform: [create(:user, email: given[:email], account: account), account])
      end

      on(:own) { expect { come_from_google }.to change(Account, :count).by(1) }

      expect(AccountBuilder).to have_received(:new).with(hash_including(email: email)).once
      expect(response).to redirect_to(%r{\Ahttp://www.example.com/app/auth/password/edit\?config=default&reset_password_token=})
      expect(User.from_email(email).accounts.count).to eq(1)
    end

    it 'has Chatwoot\'s exception for a pending installation of its Shopify app' do
      with_pending_installation
      InstallationConfig.where(name: 'ENABLE_ACCOUNT_SIGNUP').delete_all
      InstallationConfig.create!(name: 'ENABLE_ACCOUNT_SIGNUP', value: false, locked: false)
      GlobalConfig.clear_cache

      on(:own) do
        expect(register('v1')).to have_http_status(:not_found)
        register('v1', shopify_pending_install_token: pending)
        come_from_google(state: "settings/integrations/shopify?shopify_pending_install=#{pending}")
      end

      expect(Shopify::SignupService).to have_received(:new).twice
    end
  end
end
