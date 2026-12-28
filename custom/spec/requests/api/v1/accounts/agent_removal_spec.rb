# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')

# Chatwoot deletes the user of a person removed from their last account, by a
# job that waits behind all others. By then the store app may have given that
# user the store's account (Inclamo::RemovedAgentJob).
RSpec.describe 'Removing a person from their last account', type: :request do
  include ActiveJob::TestHelper
  include_context 'with app provisioning'

  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  def person(**attributes)
    create(:user, email: 'alex@example.test', account: account, role: :agent, inviter: admin, **attributes)
  end

  def remove(user)
    delete "/api/v1/accounts/#{account.id}/agents/#{user.id}", headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
    expect(account.users).not_to include(user)
  end

  def run_deletions
    perform_enqueued_jobs(only: [Inclamo::RemovedAgentJob, DeleteObjectJob])
  end

  it 'deletes their user, as Chatwoot does' do
    user = person
    remove(user)

    expect { run_deletions }.to change { User.exists?(user.id) }.from(true).to(false)
  end

  it 'deletes nobody who has another account' do
    user = person
    create(:account_user, user: user, account: create(:account))

    expect { remove(user) }.not_to have_enqueued_job(Inclamo::RemovedAgentJob)

    run_deletions
    expect(User.exists?(user.id)).to be(true)
  end

  { 'a confirmed' => true, 'an unconfirmed' => false }.each do |kind, confirmed|
    it "keeps #{kind} user whom the store app made an administrator before the job ran" do
      user = person(skip_confirmation: confirmed)
      remove(user)
      provision
      expect(response).to have_http_status(:created)

      run_deletions

      expect(User.find_by(id: user.id)&.accounts).to contain_exactly(provisioned.account)
      expect(provisioned.account.administrators).to contain_exactly(user)
    end
  end
end
