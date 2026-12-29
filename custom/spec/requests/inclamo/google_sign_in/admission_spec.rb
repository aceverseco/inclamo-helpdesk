# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# Whom Google's word lets in, one example or more for each kind of person, in
# the order Inclamo::GoogleSignIn::Admission asks about them. A mailbox Google
# does not run is in answer_spec.rb, the two pages that ask for more in
# hand_over_spec.rb.
RSpec.describe 'Sign-in with Google: who comes in', type: :request do
  include_context 'with sign-in with Google'

  let(:email) { GoogleSignInRequests::EMAIL }
  let(:account) { store_account }
  let(:strangers_password) { 'Strangers1!' }

  # What a sign-in itself writes on a user, however they sign in.
  def without_sign_in(row)
    row.except('sign_in_count', 'current_sign_in_at', 'last_sign_in_at', 'current_sign_in_ip', 'last_sign_in_ip', 'tokens', 'updated_at')
  end

  def places(user)
    AccountUser.where(user_id: user.id).order(:id).pluck(:account_id, :role, :inviter_id)
  end

  def password_opens?(password)
    post '/auth/sign_in', params: { email: email, password: password }, as: :json
    response.successful?
  end

  def signed_in_profile
    session = dashboard_session
    expect(session).to be_present
    get '/api/v1/profile', headers: session
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  # A user somebody registered with this email and never confirmed, with the
  # account the registration made for itself.
  def registered_by_a_stranger
    create(:user, email: email, password: strangers_password, skip_confirmation: false).tap do |user|
      create(:account_user, user: user, account: create(:account), role: :administrator)
      expect(user).not_to be_confirmed
    end
  end

  def invite(user, role: :agent, to: account)
    create(:account_user, user: user, account: to, role: role, inviter: to.administrators.first || create(:user, account: to, role: :administrator))
  end

  # Nothing of the user is another than before: their columns, their API key
  # and their places in accounts.
  def expect_left_as_they_were(user)
    before = [stored(user), stored(user.access_token), places(user)]
    expect { yield }.to not_change(User, :count).and not_change(Account, :count).and not_have_enqueued_job(Agents::DestroyJob)
    expect([stored(user), stored(user.access_token), places(user)]).to eq(before)
    expect(Inclamo::ProvisioningEvent.where(outcome: 'user_claimed')).to be_empty
  end

  describe 'an email without a place here' do
    it 'creates nothing for one no user has, and the login page says there is no account' do
      account

      expect { sign_in_with_google }.to not_change(User, :count).and not_change(Account, :count).and not_change(AccountUser, :count)

      expect_login_page('google-no-account')
    end

    it 'says the same of one whom an invitation waits for, and it waits on' do
      Inclamo::Invitation.ask(account: account, inviter: account.administrators.sole, email: email)

      expect { sign_in_with_google }.to not_change(User, :count).and not_change(AccountUser, :count)

      expect_login_page('google-no-account')
      expect(Inclamo::Invitation.waiting.pluck(:email)).to eq([email])
    end

    it 'says the same of a user who belongs to no account, and changes nothing of them' do
      expect_left_as_they_were(create(:user, email: email)) { sign_in_with_google }

      expect_login_page('google-no-account')
    end
  end

  describe 'a user who never confirmed the email' do
    it 'has no account when others alone added them, and stays as they were' do
      user = create(:user, email: email, name: 'Alex Invited', skip_confirmation: false)
      invite(user)

      expect_left_as_they_were(user) { sign_in_with_google }

      expect_login_page('google-no-account')
    end

    it 'comes in to the store\'s account the app gave them, with their role there and without a letter' do
      user = create(:user, email: email, name: 'Alex Invited', skip_confirmation: false)
      create(:account_user, user: user, account: account, role: :agent)

      expect { sign_in_with_google }.not_to have_enqueued_job(ActionMailer::MailDeliveryJob)

      expect(response.location).to eq("/app/accounts/#{account.id}/dashboard")
      expect(signed_in_profile).to include('email' => email, 'name' => 'Alex Invited', 'confirmed' => true,
                                           'accounts' => [include('id' => account.id, 'role' => 'agent')])
    end

    it 'is made safe first: a stranger\'s password, account and second factor are none of theirs' do
      user = registered_by_a_stranger
      own = user.accounts.sole
      user.enable_two_factor!
      user.update!(otp_required_for_login: true)
      invite(user, to: create(:account))
      create(:account_user, user: user, account: account, role: :administrator)

      sign_in_with_google

      expect(signed_in_profile['accounts']).to contain_exactly(include('id' => account.id, 'role' => 'administrator'))
      expect(password_opens?(strangers_password)).to be(false)
      expect(Account.find(own.id)).to be_present
      expect(Inclamo::ProvisioningEvent.where(outcome: 'user_claimed').pluck(:user_id, :account_id, :shop_domain, :request_id))
        .to eq([[user.id, account.id, nil, nil]])
    end

    it 'has no account once the one a stranger made for them is not theirs, and stays as they were' do
      user = registered_by_a_stranger

      expect_left_as_they_were(user) { sign_in_with_google }

      expect_login_page('google-no-account')
      expect(user.reload).not_to be_confirmed
      expect(user.valid_password?(strangers_password)).to be(true)
    end

    it 'stays as they were when the login page would refuse them' do
      user = registered_by_a_stranger
      create(:account_user, user: user, account: account, role: :agent)
      allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(false) # rubocop:disable RSpec/AnyInstance

      expect_left_as_they_were(user) { sign_in_with_google }

      expect_login_page('google-failed')
    end

    it 'is not asked for the second factor of an account that was never theirs' do
      user = registered_by_a_stranger
      user.accounts.sole.update!(enforce_mfa: true)
      invite(user, to: create(:account, enforce_mfa: true))
      create(:account_user, user: user, account: account, role: :agent)

      sign_in_with_google

      expect(dashboard_session).to be_present
    end
  end

  it 'refuses a user the login page would refuse, and changes nothing of them' do
    user = member(account, email)
    allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(false) # rubocop:disable RSpec/AnyInstance

    expect_left_as_they_were(user) { sign_in_with_google }

    expect_login_page('google-failed')
  end

  it 'signs in any other user, with their password, accounts and roles as they were' do
    user = member(account, email, role: :administrator)
    other = create(:account)
    invite(user, to: other)
    before = [without_sign_in(stored(user)), stored(user.access_token), places(user)]

    expect { sign_in_with_google }.not_to change(User, :count)

    expect(signed_in_profile['accounts']).to contain_exactly(include('id' => account.id, 'role' => 'administrator'),
                                                             include('id' => other.id, 'role' => 'agent'))
    expect([without_sign_in(stored(user)), stored(user.access_token), places(user)]).to eq(before)
    expect(user.reload.sign_in_count).to eq(1)
    expect(password_opens?('Password1!')).to be(true)
  end

  it 'opens the account they last worked in' do
    user = member(account, email)
    other = store_account('other-store.myshopify.com')
    create(:account_user, account: other, user: user, active_at: Time.current)
    AccountUser.find_by(account: account, user: user).update!(active_at: 1.day.ago)

    sign_in_with_google

    expect(response.location).to eq("/app/accounts/#{other.id}/dashboard")
  end

  it 'keeps the sessions the user has elsewhere, and lists this one' do
    user = member(account, email)
    elsewhere = user.create_new_auth_token

    expect { sign_in_with_google }.to change(user.user_sessions, :count).by(1)

    [elsewhere, dashboard_session].each do |session|
      get '/api/v1/profile', headers: session
      expect(response).to have_http_status(:ok)
    end
  end
end
