# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# The administrator's list of the people who were asked and have not answered:
# who, as what and until when; asking one again and withdrawing an invitation.
RSpec.describe 'The invitations of an account', type: :request do
  include_context 'with invitations'

  let(:account) { create(:account) }
  let(:admin) { member(account, 'boss@example.test', role: :administrator) }
  let(:others) { create(:account) }
  let(:their_admin) { member(others, 'other@example.test', role: :administrator) }
  let(:kate) { 'kate@example.test' }

  def send_again(id, by: admin)
    post "/api/v1/accounts/#{account.id}/inclamo/invitations/#{id}/send_again", headers: by.create_new_auth_token, as: :json
    response
  end

  def withdraw(id, by: admin)
    delete "/api/v1/accounts/#{account.id}/inclamo/invitations/#{id}", headers: by.create_new_auth_token, as: :json
    response
  end

  it 'shows who is waited for, as what and until when, the known and the new alike' do
    sam = member(others, 'sam@example.test')
    freeze_time
    invited(account, sam.email, by: admin, role: 'administrator')
    invited(account, kate, by: admin)
    invited(others, 'theirs@example.test', by: their_admin)

    shown = waiting(account, by: admin)

    each = { 'id' => Integer, 'letter_waits' => false, 'expires_at' => 7.days.from_now.as_json }
    expect(shown).to match([each.merge('email' => sam.email, 'role' => 'administrator'), each.merge('email' => kate, 'role' => 'agent')])
    expect(response.body).not_to include(sam.name, 'Given Name', Inclamo::Invitation.first.nonce)
  end

  it 'shows none that was answered, is too old, or is of an administrator who is none any more' do
    second = member(account, 'second@example.test', role: :administrator)
    say_yes(invited(account, kate, by: admin), name: 'Kate', password: 'KatesOwn1!')
    invited(account, 'left@example.test', by: second)
    second.account_users.sole.update!(role: :agent)
    expect(waiting(account, by: admin)).to be_empty

    invited(account, 'old@example.test', by: admin)
    travel 7.days + 1.minute
    expect(waiting(account, by: admin)).to be_empty
  end

  it 'withdraws one: its link and a letter under way are over, and there is room for another' do
    Inclamo::UserLimit.write!(account, 2)
    link = invited(account, kate, by: admin)
    id = waiting(account, by: admin).sole['id']

    expect(withdraw(id)).to have_http_status(:no_content)

    expect(waiting(account, by: admin)).to be_empty
    expect(say_yes(link, name: 'Kate', password: 'KatesOwn1!')).to have_http_status(:gone)
    expect(User.from_email(kate)).to be_nil
    expect(withdraw(id)).to have_http_status(:not_found)
    expect(add_agent(account, 'another@example.test', by: admin)).to have_http_status(:accepted)
  end

  it 'sends one again, with a new link, for another week and by whoever sent it' do
    second = member(account, 'second@example.test', role: :administrator)
    old = invited(account, kate, by: admin, role: 'administrator', availability: 'busy')
    travel 6.days

    expect(send_again(waiting(account, by: admin).sole['id'], by: second)).to have_http_status(:accepted)
    expect(response.parsed_body).to eq('invitation' => 'sent', 'message' => InvitationRequests::SENT)
    send_invitations

    expect(letters(kate).size).to eq(2)
    expect(text_of(letters(kate).last)).to include('second@example.test')
    travel 6.days
    expect(open_invitation(old)).to have_http_status(:gone)
    say_yes(link_in(letters(kate).last), name: 'Kate', password: 'KatesOwn1!')
    expect(account.account_users.find_by(user: User.from_email(kate))).to have_attributes(role: 'administrator', availability: 'busy',
                                                                                          inviter_id: second.id)
  end

  it 'refuses to send one again as adding a person is refused' do
    id = nil
    with_modified_env(INCLAMO_ACCOUNT_DAILY_LETTERS: '1') do
      invited(account, kate, by: admin)
      id = waiting(account, by: admin).sole['id']
      expect(send_again(id)).to have_http_status(:too_many_requests)
    end
    Inclamo::UserLimit.write!(account, 1)
    expect(send_again(id)).to have_http_status(:payment_required)
    expect(response.parsed_body['error']).to eq("#{I18n.t('inclamo.user_limit.reached_plan', count: 1)} #{I18n.t('inclamo.user_limit.waiting_too')}")
    expect(waiting(account, by: admin).pluck('id')).to eq([id])
  end

  it 'says of one that is sent again that no mail can leave the helpdesk, and keeps the earlier one' do
    link = invited(account, kate, by: admin)
    id = waiting(account, by: admin).sole['id']
    forget_letters

    with_modified_env(SMTP_ADDRESS: nil) { expect(send_again(id)).to have_http_status(:service_unavailable) }

    expect(response.parsed_body['error']).to start_with('No invitation was sent: this helpdesk cannot send email')
    expect(waiting(account, by: admin).sole['id']).to eq(id)
    expect(open_invitation(link)).to have_http_status(:ok)
  end

  it 'is for the account\'s administrators alone' do
    invited(account, kate, by: admin)
    id = waiting(account, by: admin).sole['id']
    agent = member(account, 'agent@example.test')

    waiting(account, by: agent)
    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body['message']).to eq('Only an administrator can manage invitations.')
    expect([send_again(id, by: agent), withdraw(id, by: agent)]).to all(have_http_status(:forbidden))
    expect(withdraw(id, by: their_admin)).to have_http_status(:unauthorized)
    delete "/api/v1/accounts/#{others.id}/inclamo/invitations/#{id}", headers: their_admin.create_new_auth_token
    expect(response).to have_http_status(:not_found)
    get "/api/v1/accounts/#{account.id}/inclamo/invitations"
    expect(response).to have_http_status(:unauthorized)
    expect(Inclamo::Invitation.waiting.count).to eq(1)
  end

  it 'is empty on an installation without the store app, also of an invitation from before' do
    invited(account, 'before@example.test', by: admin)
    id = waiting(account, by: admin).sole['id']

    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) do
      add_agent(account, kate, by: admin)
      expect(waiting(account, by: admin)).to eq([])
      expect([send_again(id), withdraw(id)]).to all(have_http_status(:not_found))
    end
    expect(waiting(account, by: admin).pluck('id')).to eq([id])
  end
end
