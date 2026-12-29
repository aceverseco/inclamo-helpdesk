# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# The letter to a person whom an administrator added: what it says, and what
# happens to one that does not go.
RSpec.describe Inclamo::Invitation::LetterJob, type: :request do
  include_context 'with invitations'

  let(:account) { create(:account, name: 'Your account is blocked') }
  let(:admin) { member(account, 'boss@example.test', role: :administrator, name: 'Call +1 555 0100') }
  let(:sam) { member(create(:account), 'sam@example.test', name: 'Sam Smith') }

  def add
    add_agent(account, sam.email, by: admin, name: 'Dear winner')
    expect(response).to have_http_status(:accepted)
  end

  def letter
    letters(sam.email).last
  end

  describe 'the letter' do
    it 'says who invites, by the address, and leads to the page' do
      add
      send_invitations

      expect(letters(sam.email).size).to eq(1)
      expect(letter.from).to eq(['hello@example.test'])
      expect(letter.subject).to eq('You are invited to an account in Inclamo Helpdesk')
      text, link = text_of(letter).split("\n\n")
      expect(text).to start_with('The person with the e-mail address boss@example.test invites you to their account in Inclamo Helpdesk.')
      expect(text).to include('Nothing changes until you do. The link works for 7 days.')
      expect(link).to match(%r{\Ahttps://helpdesk\.example\.test/inclamo/invitation/[\w=-]+\n\z})
    end

    it 'holds no words the administrator can write' do
      account.update!(locale: 'uk')
      add
      send_invitations

      expect(text_of(letter)).to match(/\AЛюдина з адресою пошти boss@example\.test запрошує вас/)
      expect(letter.encoded + text_of(letter)).not_to match(/blocked|\+1 555|winner|Sam Smith/)
    end

    it 'names of an address made to be read as a message only what is none' do
      { 'anna@example.test' => 'anna@example.test', 'anna.smith+shop@mail.example.com.ua' => 'anna.smith+shop@mail.example.com.ua',
        'your.account.is.blocked.call.us@example.test' => '…@example.test', 'wins!now@example.test' => '…@example.test',
        "#{'a' * 31}@example.test" => '…@example.test', 'anna@your-account-is-blocked.example.com' => 'anna@…',
        'анна@example.test' => '…@example.test' }.each do |address, shown|
        add
        admin.update_columns(email: address) # rubocop:disable Rails/SkipsModelValidations
        send_invitations
        expect(text_of(letter)).to include("address #{shown} invites you")
        admin.update_columns(email: 'boss@example.test') # rubocop:disable Rails/SkipsModelValidations
        forget_letters
      end
    end

    it 'does not go when the invitation is over by then, and goes when the account filled up' do
      add
      Inclamo::Invitation.sole.destroy!
      expect(logged { send_invitations }).to include("[inclamo invitation] outcome: gone\n")
      expect(letters(sam.email)).to be_empty

      add
      Inclamo::UserLimit.write!(account, 1)
      send_invitations
      expect(letters(sam.email).size).to eq(1)
    end
  end

  describe 'the letters of one mailbox' do
    let(:others) { Array.new(4) { |number| create(:account).tap { |other| member(other, "admin#{number}@example.test", role: :administrator) } } }

    def invite(other, email = sam.email)
      logged do
        expect(add_agent(other, email)).to have_http_status(:accepted)
        send_invitations(due: Time.current)
      end
    end

    def letter_waits?(other)
      waiting(other).sole['letter_waits']
    end

    it 'are three in an hour, from all accounts together, and the next waits for its turn' do
      freeze_time
      others.first(3).each { |other| invite(other) && travel(10.minutes) }
      expect(letters(sam.email).size).to eq(3)

      expect(invite(others.last)).to include("[inclamo invitation] outcome: letter_waits, account: #{others.last.id}, user: #{sam.id}\n")
      expect([letters(sam.email).size, letter_waits?(others.last), letter_waits?(others.first)]).to eq([3, true, false])

      travel 30.minutes - 1.second
      send_invitations(due: Time.current)
      expect(letters(sam.email).size).to eq(3)
      travel 1.second
      send_invitations(due: Time.current)
      expect([letters(sam.email).size, letter_waits?(others.last)]).to eq([4, false])
      say_yes(link_in(letter))
      expect(member?(others.last, sam)).to be(true)
    end

    it 'are one in an hour from one account, however often it asks, so another account\'s first letter goes at once' do
      freeze_time
      stranger, store = others
      first = nil
      ['sam@example.test', 'sam@example.test', 'sam+shop@example.test'].each do |address|
        invite(stranger, address)
        first ||= link_in(letter)
        travel 1.minute
      end
      expect(waiting(stranger).pluck('email')).to eq([sam.email])
      expect(open_invitation(first)).to have_http_status(:ok)

      Inclamo::Invitation.find_by!(account: stranger).destroy!
      2.times { invite(stranger) }
      expect(letter_waits?(stranger)).to be(true)
      invite(store)

      expect(ActionMailer::Base.deliveries.size).to eq(2)
      expect(letter_waits?(store)).to be(false)
      travel 1.hour
      send_invitations(due: Time.current)
      expect(ActionMailer::Base.deliveries.size).to eq(3)
    end

    it 'keep their turn, whatever other accounts ask meanwhile' do
      freeze_time
      *strangers, store = others
      strangers.each { |stranger| invite(stranger) }
      invite(store)

      3.times do
        travel 15.minutes
        strangers.each do |stranger|
          Inclamo::Invitation.where(account: stranger).destroy_all
          invite(stranger)
        end
      end
      expect(letters(sam.email).size).to eq(3)
      travel 15.minutes
      send_invitations(due: Time.current)

      expect(letters(sam.email).size).to eq(6)
      say_yes(link_in(letters(sam.email).find { |one| text_of(one).include?('admin3@example.test') }))
      expect(member?(store, sam)).to be(true)
    end
  end

  describe 'a letter that does not go' do
    let(:webhook) { 'https://chat.example.test/hook' }
    let(:key) { 'INCLAMO_OPERATOR_ALARM::invitation_letter' }
    # What reached the operator's chat.
    let(:alarms) { [] }

    around { |example| with_modified_env(ALERT_WEBHOOK_URL: webhook) { example.run } }

    before do
      stub_request(:post, webhook).to_return do |request|
        alarms << JSON.parse(request.body)['text']
        { status: 200 }
      end
    end

    after { Redis::Alfred.delete(key) }

    # What the mail server answers from now on.
    def mail_server(error, words)
      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(error, words) # rubocop:disable RSpec/AnyInstance
    end

    def waits?
      enqueued_jobs.any? { |job| job[:job] == described_class }
    end

    def expect_nothing_personal(log)
      [log, *alarms].each { |text| expect(text).not_to match(%r{sam@|boss@|unknown here|/inclamo/invitation/}) }
    end

    it 'goes again with the same link, and tells the operator after an hour' do
      mail_server(Net::OpenTimeout, "no answer for #{sam.email}")
      add
      log = logged { 5.times { send_invitations } }
      expect([alarms, waits?]).to eq([[], true])

      log += logged { send_invitations }

      expect(waits?).to be(false)
      expect(alarms).to contain_exactly(a_string_including('Invitations on helpdesk.example.test', 'Net::OpenTimeout', 'SMTP_ADDRESS'))
      expect(log).to include('[inclamo invitation] outcome: letter_not_sent, account: ')
      expect_nothing_personal(log)
    end

    it 'arrives when the server takes letters again' do
      mail_server(Net::SMTPServerBusy, 'later')
      add
      send_invitations
      expect(letters(sam.email)).to be_empty

      allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_call_original # rubocop:disable RSpec/AnyInstance
      send_invitations

      say_yes(link_in(letter))
      expect(member?(account, sam)).to be(true)
      expect(alarms).to be_empty
    end

    it 'tells the operator at once when the server refuses it for good' do
      mail_server(Net::SMTPFatalError, "550 5.1.1 <#{sam.email}> unknown here")
      add

      log = logged { send_invitations }

      expect(waits?).to be(false)
      expect(alarms).to contain_exactly(a_string_including('Net::SMTPFatalError'))
      expect(log).to include('[inclamo invitation] outcome: letter_refused, account: ')
      expect_nothing_personal(log)
    end
  end

  it 'is given nothing personal and nothing that opens the page' do
    add

    waiting = enqueued_jobs.find { |job| job[:job] == described_class }
    name = waiting[:args].sole
    expect(name).to match(/\A\h{32}\z/)
    open_invitation("https://helpdesk.example.test/inclamo/invitation/#{Base64.urlsafe_encode64(name.to_json, padding: false)}")
    expect(response).to have_http_status(:gone)
  end
end
