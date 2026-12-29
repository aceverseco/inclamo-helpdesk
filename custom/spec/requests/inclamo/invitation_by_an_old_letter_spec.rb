# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# A person whom an administrator added before the helpdesk asked people first:
# a member who never confirmed the e-mail, with Chatwoot's letter in the mailbox
# (Inclamo::Invitation.in_place_of_memberships).
RSpec.describe 'A user whom others added before people were asked first', type: :request do
  include_context 'with invitations'

  let(:account) { create(:account) }
  let(:admin) { member(account, 'boss@example.test', role: :administrator) }
  let(:other) { create(:account) }
  let(:their_admin) { member(other, 'mallory@example.test', role: :administrator) }
  let(:email) { 'kate@example.test' }
  let!(:kate) do
    added_in_the_old_way(account, admin, email, role: 'administrator', availability: 'busy')
    added_in_the_old_way(other, their_admin, email)
    User.from_email(email)
  end

  def added_in_the_old_way(account, admin, email, **)
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { add_agent(account, email, by: admin, **) }
    expect(response).to have_http_status(:ok)
  end

  # The link of a registration's letter.
  def open_the_letter
    post '/auth/confirmation', params: { confirmation_token: kate.confirmation_token }, as: :json
    response
  end

  # The link of an invitation's letter, and of the one for a forgotten password.
  def set_a_password
    token = kate.send(:set_reset_password_token)
    put '/auth/password', params: { reset_password_token: token, password: 'KatesOwn1!', password_confirmation: 'KatesOwn1!' }, as: :json
    response
  end

  def expect_to_be_asked_by(theirs, administrator, role)
    expect(waiting(theirs, by: administrator)).to match([hash_including('email' => email, 'role' => role)])
  end

  def expect_to_be_asked_by_both
    expect(kate.reload).to be_confirmed
    expect(kate.accounts).to be_empty
    expect_to_be_asked_by(account, admin, 'administrator')
    expect_to_be_asked_by(other, their_admin, 'agent')
    send_invitations
    expect(letters(email).last(2).map(&:subject)).to eq(['You are invited to an account in Inclamo Helpdesk'] * 2)
  end

  it 'is still a member, and stays one until the letter is opened' do
    expect(kate).not_to be_confirmed
    expect(kate.accounts).to contain_exactly(account, other)
  end

  it 'sets a password by the letter, and is asked by each of the accounts' do
    expect(set_a_password).to have_http_status(:ok)
    # The answer tells the dashboard of no account of theirs.
    expect(response.parsed_body.dig('data', 'accounts')).to eq([])

    expect_to_be_asked_by_both
    say_yes(link_in(letters(email).find { |letter| text_of(letter).include?('boss@example.test') }))
    expect(kate.reload.account_users.sole).to have_attributes(account_id: account.id, role: 'administrator', availability: 'busy',
                                                              inviter_id: admin.id)
  end

  it 'is asked by each too when a letter confirms the e-mail alone' do
    expect(open_the_letter).to have_http_status(:ok)

    expect(response.parsed_body.dig('data', 'accounts')).to eq([])
    expect_to_be_asked_by_both
  end

  it 'keeps the account that nobody invited them to, which is theirs' do
    own = create(:account_user, user: kate, account: create(:account), role: :administrator).account

    open_the_letter

    expect(kate.reload.accounts).to contain_exactly(own)
  end

  it 'is asked by nobody whose administrator is none any more' do
    their_admin.account_users.sole.update!(role: :agent)

    open_the_letter

    expect(kate.reload.accounts).to be_empty
    expect(Inclamo::Invitation.pluck(:account_id)).to eq([account.id])
  end

  it 'waits in the list without a letter when the account has none left today, and is sent one when asked again' do
    [account, other].each { |full| full.update!(limits: { emails: 0 }) }
    open_the_letter
    send_invitations
    expect(letters(email)).to be_empty

    account.update!(limits: {})
    id = waiting(account, by: admin).sole['id']
    post "/api/v1/accounts/#{account.id}/inclamo/invitations/#{id}/send_again", headers: admin.create_new_auth_token, as: :json
    send_invitations
    expect(letters(email).size).to eq(1)
  end

  it 'has the old letter end with the accounts of others when the store app makes the user safe' do
    provision(admin: { email: email, name: 'Kate Owner' })

    expect(kate.reload).to be_confirmed
    expect(kate.accounts).to contain_exactly(provisioned.account)
    expect(open_the_letter).to have_http_status(:unprocessable_entity)
    expect(Inclamo::Invitation.count).to eq(0)
  end

  it 'has nothing to do with another e-mail of a person who said yes, who changes it where they are signed in' do
    say_yes(invited(create(:account).tap { |own| member(own, 'new-boss@example.test', role: :administrator) }, 'sam@example.test'),
            name: 'Sam', password: 'SamsOwn1!')
    sam = User.from_email('sam@example.test')
    sam.update!(email: 'sam.smith@example.test')
    cookies['cw_d_session_info'] = sam.create_new_auth_token.to_json

    post '/auth/confirmation', params: { confirmation_token: sam.reload.confirmation_token }, as: :json

    expect(sam.reload.email).to eq('sam.smith@example.test')
    expect(sam.account_users.count).to eq(1)
  end

  it 'joins at once on an installation without the store app' do
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { set_a_password }

    expect(kate.reload.accounts).to contain_exactly(account, other)
  end
end
