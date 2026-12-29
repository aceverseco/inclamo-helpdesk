# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/erasure_requests')

# The record of how a website's account was made goes with the account, by an
# erasure and by the operator's console, and holds neither back.
RSpec.describe 'The deletion of a website account', type: :request do
  include_context 'with app provisioning'
  include ErasureRequests

  let(:email) { 'owner@example.test' }

  def make
    Inclamo::Provisioning::WebsiteAccountForProvedEmail
      .new(email: email, website_url: 'https://example.com', language: 'en', made_via: 'operator').call
  end

  # Another one for the same person, with nothing of the first.
  def expect_another(first)
    second = make
    expect(second).to be_made
    expect(second.account.id).not_to eq(first.id)
    expect(Inclamo::WebsiteAccount.sole).to have_attributes(account_id: second.account.id, user_id: User.from_email(email).id)
    expect([second.account.inboxes.count, second.account.conversations.count, second.account.account_users.count]).to eq([1, 0, 1])
  end

  it 'by the erasure of the store it was tied to leaves no record, and the person can get another' do
    travel_to(Time.utc(2026, 12, 29, 10)) do
      account = make.account
      create(:conversation, account: account, inbox: account.inboxes.sole)
      Inclamo::Provisioning.link!(ProvisioningRequests::STORE, account.id)
      remove_app
      ask_erasure
      expect(response.parsed_body['state']).to eq('scheduled')

      travel 7.days + 1.minute
      run_erasures

      expect(store_record.state).to eq('erased')
      expect(Account.exists?(account.id)).to be(false)
      expect(Inclamo::WebsiteAccount.count).to eq(0)
      # They were in this account only.
      expect(User.from_email(email)).to be_nil
      expect_another(account)
    end
  end

  # What the store app was told of the account is not the erasure's to remove:
  # the app is still to hear that the account is gone.
  it 'finishes while the notice for the store app stays, with the account\'s number and creation time and nothing else of it' do
    travel_to(Time.utc(2026, 12, 29, 10)) do
      account = make.account
      Inclamo::WebsiteAccountNotice.make_missing
      Inclamo::Provisioning.link!(ProvisioningRequests::STORE, account.id)
      remove_app
      ask_erasure

      travel 7.days + 1.minute
      run_erasures

      expect(store_record.state).to eq('erased')
      expect(Account.exists?(account.id)).to be(false)
      expect(Inclamo::WebsiteAccountNotice.sole).to have_attributes(account_id: account.id, account_created_at: Time.utc(2026, 12, 29, 10))
      expect(Inclamo::WebsiteAccountNotice.waiting.count).to eq(1)
    end
  end

  it 'in the operator\'s console leaves no record, and the person, who stays, can get another' do
    first = make
    create(:conversation, account: first.account, inbox: first.account.inboxes.sole)
    # Rows that hold an account back: the setup was opened and finished, and a
    # right of the AI changed (Custom::DeleteObjectJob removes them first).
    Inclamo::SetupState.create!(account: first.account, completed_at: Time.current)
    Inclamo::AiPolicy.create!(account: first.account, action: 'cancel', mode: 'forbidden')
    console = create(:super_admin)

    sign_in(console, scope: :super_admin)
    delete "/super_admin/accounts/#{first.account.id}"
    expect(response).to have_http_status(:redirect)
    perform_enqueued_jobs(only: DeleteObjectJob)

    expect(Account.exists?(first.account.id)).to be(false)
    expect([Inclamo::WebsiteAccount, Inclamo::SetupState, Inclamo::AiPolicy].map(&:count)).to eq([0, 0, 0])
    expect(User.from_email(email)).to eq(first.user)
    expect_another(first.account)
  end

  it 'of its person in the operator\'s console leaves the account a website account, with its record' do
    first = make
    create(:user, account: first.account, role: :administrator)
    console = create(:super_admin)

    sign_in(console, scope: :super_admin)
    delete "/super_admin/users/#{first.user.id}"

    expect(User.from_email(email)).to be_nil
    expect(Inclamo::WebsiteAccount.sole).to have_attributes(account_id: first.account.id, user_id: nil, made_via: 'operator', language: 'en')
    expect(Inclamo::WebsiteAccount.account?(first.account)).to be(true)
  end
end
