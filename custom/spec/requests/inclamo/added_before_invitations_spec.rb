# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# A colleague whom a store's administrator added before the helpdesk asked
# people first (Inclamo::Invitation): a member who never confirmed the e-mail,
# with Chatwoot's letter in the mailbox and a place to work in already.
RSpec.describe 'A colleague added before people were asked first', type: :request do
  include_context 'with invitations'

  let!(:account) { store_account }
  let!(:admin) { account.administrators.sole }
  let(:email) { 'kate@example.test' }
  let(:inbox) { create(:inbox, account: account) }
  let(:team) { create(:team, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let!(:kate) do
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { add_agent(account, email, by: admin, availability: 'busy') }
    User.from_email(email).tap do |user|
      create(:inbox_member, inbox: inbox, user: user)
      create(:team_member, team: team, user: user)
      conversation.update!(assignee: user)
    end
  end

  let(:place) { { role: 'agent', availability: 'busy', inviter_id: admin.id } }

  def work_of(user)
    [user.inboxes.where(account: account).to_a, user.teams.to_a, conversation.reload.assignee]
  end

  def expect_everything_kept
    perform_enqueued_jobs(only: Agents::DestroyJob)
    expect(kate.reload).to be_confirmed
    expect(kate.account_users.find_by!(account: account)).to have_attributes(place)
    expect(work_of(kate)).to eq([[inbox], [team], kate])
    expect(Inclamo::Invitation.count).to eq(0)
  end

  it 'sets a password by the letter and has the account, the inbox, the team and the conversation' do
    expect(kate).not_to be_confirmed
    token = kate.send(:set_reset_password_token)

    put '/auth/password', params: { reset_password_token: token, password: 'KatesOwn1!', password_confirmation: 'KatesOwn1!' }, as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig('data', 'accounts').pluck('id')).to eq([account.id])
    expect_everything_kept
  end

  it 'has them too when a letter confirms the e-mail alone' do
    post '/auth/confirmation', params: { confirmation_token: kate.confirmation_token }, as: :json

    expect(response).to have_http_status(:ok)
    expect_everything_kept
  end

  it 'has them too when the store app signs them in' do
    ask_entry(staff: { email: email })

    expect(response).to have_http_status(:ok)
    expect_everything_kept
  end

  it 'has them too when the store app names them for a store of their own' do
    provision('kates-own.myshopify.com', admin: { email: email, name: 'Kate Owner' })

    expect(response).to have_http_status(:created)
    expect(kate.accounts.count).to eq(2)
    expect_everything_kept
  end
end
