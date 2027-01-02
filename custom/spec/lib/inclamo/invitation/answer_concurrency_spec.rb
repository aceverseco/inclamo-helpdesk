# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')

# Two presses for one new person at the same moment, and two accounts that write
# to one mailbox. Each has a database connection of its own and has to see the
# other's commit, so these examples run outside a transaction and remove what
# they made.
RSpec.describe Inclamo::Invitation::Answer do
  self.use_transactional_tests = false

  let(:email) { "invited-#{SecureRandom.hex(4)}@example.test" }
  let(:administrators) { create_list(:user, 2) }
  let(:accounts) do
    administrators.map { |administrator| create(:account_user, account: create(:account), user: administrator, role: :administrator).account }
  end
  let(:person) { User.where(email: email).sole }

  around do |example|
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: 'a-secret-of-the-specs', SMTP_ADDRESS: 'mail.example.test',
                      MAILER_SENDER_EMAIL: 'Helpdesk <hello@example.test>') { example.run }
  end

  after do
    users = administrators + User.where(email: email).to_a
    accounts.each { |account| remove_account(account) }
    NotificationSetting.where(user_id: users.map(&:id)).delete_all
    AccessToken.where(owner: users).delete_all
    User.where(id: users.map(&:id)).delete_all
    Redis::Alfred.scan_each(match: 'INCLAMO_INVITATION_LETTERS::*') { |key| Redis::Alfred.delete(key) }
  end

  def invitation(number)
    Inclamo::Invitation.ask(account: accounts[number], inviter: administrators[number], email: email)
  end

  def press(invitation, password)
    -> { described_class.new(Inclamo::Invitation.find(invitation.id), name: 'Alex Example', password: password).call.outcome }
  end

  it 'makes one user and one membership of two presses of a link' do
    asked = invitation(0)

    waited, *outcomes = one_held(Inclamo::Provisioning::NewAccount, :administrator,
                                 press(asked, 'FirstPassw0rd!'), press(asked, 'SecondPassw0rd!'))

    expect([waited, outcomes]).to eq([true, %i[welcome member]])
    expect(person.valid_password?('FirstPassw0rd!')).to be(true)
    expect(person.account_users.sole.account_id).to eq(accounts.first.id)
  end

  it 'makes one user, in both accounts, of the yes to each' do
    links = [invitation(0), invitation(1)]

    waited, *outcomes = one_held(Inclamo::Provisioning::NewAccount, :give_password,
                                 press(links.first, 'FirstPassw0rd!'), press(links.last, 'SecondPassw0rd!'))

    expect([waited, outcomes]).to eq([true, %i[welcome accepted]])
    expect(person.valid_password?('FirstPassw0rd!')).to be(true)
    expect(person.account_users.pluck(:account_id)).to match_array(accounts.map(&:id))
  end

  it 'lets one of two accounts have the last place in the hour of a mailbox' do
    [-1, -2].each { |other| Inclamo::Invitation::LetterTurn.new(email, other).take }

    waited, *letters_wait = one_held(Inclamo::Provisioning::PersonName, :read,
                                     -> { invitation(0).letter_waits? }, -> { invitation(1).letter_waits? })

    expect([waited, letters_wait]).to eq([true, [false, true]])
  end
end
