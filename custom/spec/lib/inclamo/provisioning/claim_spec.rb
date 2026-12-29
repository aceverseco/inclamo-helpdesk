# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')

# What Claim does to one user: everything somebody who never proved the email
# could hold is replaced or removed, or nothing is.
RSpec.describe Inclamo::Provisioning::Claim do
  include ActiveJob::TestHelper

  let(:registered_password) { 'Strangers1!' }
  let!(:user) { create(:user, email: 'alex@example.test', name: 'Somebody Else', password: registered_password, skip_confirmation: false) }

  def claim(name: nil)
    described_class.new(user, name: name).call
  end

  # Every column of the user as the database has it.
  def stored
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  def store_account(state: 'active')
    account = create(:account)
    Inclamo::ProvisionedAccount.create!(shop_domain: "store-#{account.id}.myshopify.com", account: account, state: state)
    account
  end

  def two_factor
    user.enable_two_factor!
    user.generate_backup_codes!
    user.update!(otp_required_for_login: true, consumed_timestep: 1)
  end

  it 'is given the user with an email, whatever its case, and nobody for another one' do
    expect(described_class.user_of('Alex@Example.test')).to eq(user)
    expect(described_class.user_of('sam@example.test')).to be_nil
  end

  describe 'an unconfirmed user' do
    it 'is confirmed, with a password nobody knows, and gets no letter' do
      expect { claim }.to not_have_enqueued_job(ActionMailer::MailDeliveryJob).and not_change { ActionMailer::Base.deliveries.size }

      user.reload
      expect(user).to be_confirmed
      expect(user.valid_password?(registered_password)).to be(false)
      expect(user.encrypted_password).to be_present
    end

    it 'has no session, and none in the list of them' do
      tokens = Array.new(2) { user.create_token }
      user.save!
      tokens.each { |token| user.user_sessions.create!(client_id: token.client) }

      claim

      expect(user.reload.tokens).to be_empty
      expect(user.user_sessions).to be_empty
      tokens.each { |token| expect(user.valid_token?(token.token, token.client)).to be(false) }
    end

    it 'has another API key and another key of live updates' do
      key = user.access_token.token
      live = user.pubsub_token

      claim

      expect(user.reload.access_token.token).to be_present
      expect(user.access_token.token).not_to eq(key)
      expect(AccessToken.find_by(token: key)).to be_nil
      expect(user.pubsub_token).to be_present
      expect(user.pubsub_token).not_to eq(live)
    end

    it 'gets an API key when it had none' do
      user.access_token.destroy!
      user.reload

      claim

      expect(user.reload.access_token.token).to be_present
    end

    it 'has no browser or phone that gets its notices, and those of others stay' do
      others = create(:notification_subscription, user: create(:user), identifier: 'theirs')
      create(:notification_subscription, user: user, identifier: 'a browser')
      create(:notification_subscription, :fcm, user: user, identifier: 'a phone')

      claim

      expect(NotificationSubscription.all).to contain_exactly(others)
    end

    it 'has no second factor' do
      two_factor

      claim

      expect(user.reload).to have_attributes(otp_required_for_login: false, otp_secret: nil, consumed_timestep: nil)
      expect(user).not_to be_backup_codes_generated
    end

    it 'has no letter that still works: a confirmation, a password, a change of email' do
      password_token = user.send(:set_reset_password_token)
      user.update_columns(unconfirmed_email: 'stranger@example.test', confirmation_token: 'a-letter')

      claim

      expect(user.reload).to have_attributes(email: 'alex@example.test', unconfirmed_email: nil, confirmation_token: nil, reset_password_token: nil)
      expect(User.with_reset_password_token(password_token)).to be_nil
    end

    it 'takes the name it is given, and keeps its own when it is given none' do
      described_class.new(user).call
      expect(user.reload.name).to eq('Somebody Else')

      user.update_columns(confirmed_at: nil)
      claim(name: 'Alex Example')
      expect(user.reload.name).to eq('Alex Example')
    end

    it 'is claimed whatever today\'s rules say of its columns' do
      user.update_columns(name: '')

      expect(claim).to be_present
      expect(user.reload).to be_confirmed
    end

    it 'says who it was and which accounts they left, and nothing else' do
      own = create(:account_user, user: user, account: create(:account), role: :administrator).account

      expect(claim.to_h).to eq(user_id: user.id, left_account_ids: [own.id])
    end

    it 'is claimed once: the second call finds a confirmed user and does nothing' do
      read_before = User.find(user.id)
      expect(claim).to be_present
      before = stored

      expect(claim).to be_nil
      expect(described_class.new(read_before).call).to be_nil
      expect(stored).to eq(before)
    end
  end

  describe 'its accounts' do
    let(:own) { create(:account) }

    before { create(:account_user, user: user, account: own, role: :administrator) }

    it 'leaves the one nobody invited it to, which stays with its content and its other users' do
      other_member = create(:user, account: own, role: :agent)
      inbox = create(:inbox, account: own)
      create(:inbox_member, inbox: inbox, user: user)
      conversation = create(:conversation, account: own, inbox: inbox, assignee: user)

      perform_enqueued_jobs { claim }

      expect(user.reload.account_users).to be_empty
      expect(own.reload.users).to contain_exactly(other_member)
      expect(conversation.reload.assignee_id).to be_nil
      expect(user.inbox_members).to be_empty
      expect(user.notification_settings).to be_empty
    end

    it 'leaves the ones others added it to, a store\'s too, and keeps every store\'s of its own, with its role' do
      added = [create(:account), store_account].each do |account|
        create(:account_user, user: user, account: account, role: :agent, inviter: create(:user, account: account, role: :administrator))
      end
      stores = [store_account, store_account(state: 'suspended')]
      stores.each { |account| create(:account_user, user: user, account: account, role: :administrator) }

      expect(claim.left_account_ids).to eq([own, *added].map(&:id))

      expect(user.reload.account_users.pluck(:account_id, :role))
        .to contain_exactly([stores.first.id, 'administrator'], [stores.last.id, 'administrator'])
    end

    it 'keeps its place, also one somebody gave it, in the account it is let into by the caller' do
      added = create(:account)
      create(:account_user, user: user, account: added, role: :agent, inviter: create(:user, account: added, role: :administrator))

      expect(described_class.new(user, account: added).call.left_account_ids).to eq([own.id])
      expect(user.reload.account_users.pluck(:account_id, :role)).to eq([[added.id, 'agent']])
    end
  end

  describe 'a confirmed user' do
    it 'is not touched to the last column, whatever it holds' do
      user.confirm
      token = user.create_token
      two_factor
      key = user.access_token.token
      create(:notification_subscription, user: user)
      own = create(:account_user, user: user, account: create(:account), role: :administrator)
      before = stored

      expect(claim(name: 'Alex Example')).to be_nil

      expect(stored).to eq(before)
      expect(user.reload.access_token.token).to eq(key)
      expect(user.valid_token?(token.token, token.client)).to be(true)
      expect(user.notification_subscriptions.count).to eq(1)
      expect(user.account_users).to contain_exactly(own)
    end
  end

  # Each copy of the user is what a request that came with the earlier session,
  # key or letter has read, and is still busy with when the claim is done.
  describe 'a request that began before the claim' do
    let(:copies) { Array.new(4) { User.find(user.id) } }

    after { Current.reset }

    def expect_refused(copy)
      Current.user = copy
      expect { yield copy }.to raise_error(ActiveRecord::StaleObjectError)
    end

    it 'writes no password, email, session or confirmation over it' do
      copies
      claim
      before = stored

      expect_refused(copies[0]) { |copy| copy.update!(password: 'Strangers2!') }
      expect_refused(copies[1]) { |copy| copy.update!(email: 'stranger@example.test') }
      expect_refused(copies[2], &:create_new_auth_token)
      expect_refused(copies[3], &:confirm)

      expect(stored).to eq(before)
    end

    it 'draws no new API key and registers no phone' do
      copies.first.access_token
      claim
      key = AccessToken.find_by!(owner: user).token

      expect_refused(copies.first) { |copy| copy.access_token.regenerate_token }
      expect_refused(copies.first) do |copy|
        phone = { subscription_type: 'fcm', subscription_attributes: { device_id: 'a phone' } }
        NotificationSubscriptionBuilder.new(user: copy, params: phone).perform
      end

      expect(AccessToken.find_by!(owner: user).token).to eq(key)
      expect(NotificationSubscription.where(user_id: user.id)).to be_empty
    end

    it 'does not delete the user' do
      copy = copies.first
      claim
      before = stored

      expect_refused(copy, &:destroy)

      expect(stored).to eq(before)
      expect(AccessToken.find_by(owner: user)).to be_present
    end

    # Chatwoot reads the user anew under a lock before it turns the factor on.
    it 'turns on no second factor and gets no backup codes' do
      user.enable_two_factor!
      copy = copies.first
      claim
      before = stored

      expect_refused(copy) { |one| one.mfa_service.verify_and_activate! }

      expect(stored).to eq(before)
    end

    it 'is known by the user it read, also when it reads them anew' do
      copy = copies.first
      expect(copy).not_to be_inclamo_claimed_since_read
      claim

      expect(copy).to be_inclamo_claimed_since_read
      expect(copy.reload).to be_inclamo_claimed_since_read
      expect_refused(copy) { |one| one.update!(name: 'Stranger') }
      expect(user).not_to be_inclamo_claimed_since_read
      expect(User.find(user.id)).not_to be_inclamo_claimed_since_read
    end

    it 'is not taken for one by a user read with some of the columns only' do
      partly = User.select(:id, :name).find(user.id)
      claim

      expect(partly).not_to be_inclamo_claimed_since_read
    end

    it 'writes as before when the user was confirmed by their own letter, or is unconfirmed still' do
      copies[0].update!(display_name: 'Unconfirmed')
      user.confirm
      copies[1].update!(display_name: 'Confirmed')

      expect(user.reload).to have_attributes(display_name: 'Confirmed', confirmed_at: be_present)
      copies[2].destroy!
      expect(User.exists?(user.id)).to be(false)
    end
  end

  describe 'a caller that fails afterwards' do
    it 'leaves the user, the key, the subscriptions and the accounts as they were, and takes them out of nothing' do
      own = create(:account_user, user: user, account: create(:account), role: :administrator)
      create(:notification_subscription, user: user)
      key = user.access_token.token
      before = stored

      expect do
        ActiveRecord::Base.transaction(requires_new: true) do
          claim
          raise ActiveRecord::Rollback
        end
      end.not_to have_enqueued_job(Agents::DestroyJob)

      expect(stored).to eq(before)
      expect(AccessToken.find_by(token: key).owner).to eq(User.find(user.id))
      expect(NotificationSubscription.where(user_id: user.id).count).to eq(1)
      expect(AccountUser.exists?(own.id)).to be(true)
    end
  end
end
