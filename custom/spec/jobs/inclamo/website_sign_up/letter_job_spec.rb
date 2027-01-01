# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# Which letter a request to sign up by e-mail is answered with, how many one
# mailbox gets, and what happens to one that does not go.
RSpec.describe Inclamo::WebsiteSignUp::LetterJob, type: :request do
  include_context 'with sign-up by e-mail'

  let(:email) { 'alex@example.test' }
  let(:new_person) { 'Finish creating your Inclamo Helpdesk account' }
  let(:known_person) { 'You already have an Inclamo Helpdesk account' }

  def ask(address = email)
    described_class.perform_later Inclamo::WebsiteSignUp::Registration.ask(address, { website: 'https://example.com', language: 'en' })
  end

  # A user with an account of their own, as the store app makes them.
  def known(address = email)
    member(create(:account), address)
  end

  # What the letter to the address says it is, nil without one.
  def answer(address = email)
    ActionMailer::Base.deliveries.clear
    ask(address)
    send_letters
    letters(address).sole.subject if letters(address).any?
  end

  def text_of(letter)
    letter.body.decoded.force_encoding('UTF-8')
  end

  def expect_outcome(outcome, &)
    expect(logged(&)).to include("[inclamo sign-up] outcome: #{outcome}\n")
  end

  # What the mail server answers from now on.
  def mail_server(error, words)
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(error, words) # rubocop:disable RSpec/AnyInstance
  end

  def mail_server_takes_letters
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_call_original # rubocop:disable RSpec/AnyInstance
  end

  describe 'the letter' do
    it 'is a new person\'s for an address nobody has, and nobody has it afterwards' do
      expect_outcome('letter_to_new') { expect { answer }.not_to(change { made }) }

      expect(letters.sole.subject).to eq(new_person)
      expect(Inclamo::WebsiteSignUp::Registration.of_link(secret_of(link_in(letters.sole)))).to have_attributes(email: email)
    end

    it 'is a known person\'s for a user who has an account of their own, with no link in it' do
      known

      expect_outcome('letter_to_known') { expect(answer).to eq(known_person) }

      expect(sign_up_keys.grep(/LINK/)).to be_empty
    end

    it 'has the link for a user who confirmed the address and has no account of their own, and changes nothing of theirs' do
      users = [create(:user, email: email), create(:user, email: 'sam@example.test', account: create(:account), inviter: create(:user))]
      before = users.map { |user| stored(user) }

      expect_outcome('letter_to_user') { expect(answer).to eq(new_person) }
      expect(text_of(letters.sole)).to start_with('You already sign in to Inclamo Helpdesk with this e-mail.')
      expect(Inclamo::WebsiteSignUp::Registration.of_link(secret_of(link_in(letters.sole)))).to have_attributes(email: email)
      expect_outcome('letter_to_user') { answer('sam@example.test') }

      expect(users.map { |user| stored(user) }).to eq(before)
    end

    it 'is a new person\'s for a user nobody confirmed, whom somebody invited' do
      user = create(:user, email: email, account: create(:account), inviter: create(:user), skip_confirmation: false)
      before = stored(user)

      expect(answer).to eq(new_person)

      expect(stored(user)).to eq(before)
    end

    it 'is a known person\'s for another spelling of a mailbox that has a website account, and of no other' do
      Inclamo::Provisioning::WebsiteAccountForProvedEmail.new(email: 'na.me@gmail.com', website_url: 'https://example.com', language: 'en',
                                                              made_via: 'operator').call
      create(:user, email: 'invited@example.test', account: create(:account), inviter: create(:user))

      expect(answer('name+shop@gmail.com')).to eq(known_person)
      expect(answer('names@gmail.com')).to eq(new_person)
      # A person without a website account is not compared this way.
      expect(answer('invited+shop@example.test')).to eq(new_person)
    end

    it 'is none when the way was closed since, or the request is a day old' do
      ask
      expect_outcome('closed') { with_modified_env(INCLAMO_SIGNUP_EMAIL: nil) { send_letters } }
      ask
      expect_outcome('letter_too_late') { travel_to(25.hours.from_now) { send_letters } }

      expect(letters).to be_empty
      expect(sign_up_keys).to be_empty
    end
  end

  describe 'when the day\'s accounts were made after the request' do
    after { Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::website_sign_up_day') }

    # Midday, so the example is within one day.
    before do
      travel_to(Time.now.utc.beginning_of_day + 12.hours)
      Inclamo::WebsiteAccount.create!(account: create(:account), made_via: 'google', language: 'en',
                                      terms_version: '1', terms_accepted_at: Time.current)
    end

    around { |example| with_modified_env(INCLAMO_SIGNUP_DAILY_LIMIT: '1', ALERT_WEBHOOK_URL: nil) { example.run } }

    it 'is none with a link, and a known person has theirs' do
      expect_outcome('too_many_today') { expect(answer).to be_nil }
      create(:user, email: 'sam@example.test')
      expect_outcome('too_many_today') { expect(answer('sam@example.test')).to be_nil }
      expect(sign_up_keys.grep(/LINK|LETTER::/)).to be_empty

      known
      expect(answer).to eq(known_person)
    end
  end

  describe 'how many one mailbox gets' do
    it 'is three in an hour, whoever asks and however the address is spelled' do
      expect(%w[alex@example.test alex+1@example.test alex+2@example.test].map { |spelling| answer(spelling) }).to all(eq(new_person))

      expect_outcome('letters_limited') { expect(answer).to be_nil }
      expect(answer('alex+3@example.test')).to be_nil
      expect(answer('sam@example.test')).to eq(new_person)
    end

    it 'counts those of a known person too, and has a place free again an hour after its letter' do
      known
      expect(Array.new(4) { answer }).to eq([known_person, known_person, known_person, nil])

      places = sign_up_keys.grep(/LETTERS/)
      expect(places.size).to eq(3)
      expect(places.join).not_to include('alex')
      places.each { |place| expect(Redis::Alfred.ttl(place)).to be_between(59.minutes.to_i, 1.hour.to_i) }

      Redis::Alfred.delete(places.first)
      expect(answer).to eq(known_person)
    end

    it 'counts a letter that is tried again once' do
      mail_server(Net::OpenTimeout, 'no answer')
      ask
      3.times { send_letters }
      expect(sign_up_keys.grep(/LETTERS/).size).to eq(1)

      mail_server_takes_letters
      send_letters
      expect(letters.size).to eq(1)
      expect(Array.new(3) { answer }).to eq([new_person, new_person, nil])
    end
  end

  describe 'a letter that does not go' do
    let(:webhook) { 'https://chat.example.test/hook' }
    let(:key) { 'INCLAMO_OPERATOR_ALARM::website_sign_up_letter' }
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

    # When the job goes again, nil when it does not.
    def next_attempt
      enqueued_jobs.find { |job| job[:job] == described_class }&.fetch(:at, nil)
    end

    # Nothing of the person, and nothing the server said, is in any of it.
    def expect_nothing_personal(log)
      [log, *alarms].each { |text| expect(text).not_to match(%r{alex|example\.com|unknown here|/inclamo/sign-up/confirm}) }
    end

    it 'goes again for an hour, then alarms the operator and gives up' do
      mail_server(Net::OpenTimeout, "no answer for #{email}")
      waited = []

      log = logged do
        freeze_time do
          ask
          5.times { send_letters && waited.push((next_attempt - Time.now.to_f).round) }
          expect(alarms).to be_empty
          send_letters
        end
      end

      expect(waited).to eq([1, 4, 10, 20, 25].map { |minutes| minutes * 60 })
      expect(next_attempt).to be_nil
      expect(alarms).to contain_exactly(a_string_including('helpdesk.example.test', 'Net::OpenTimeout', 'SMTP_ADDRESS'))
      expect(log).to include("[inclamo sign-up] outcome: letter_not_sent\n")
      expect_nothing_personal(log)
      expect(sign_up_keys.grep(/LETTER::/)).to be_empty
    end

    it 'arrives when the server takes letters again, with a link that works and without an alarm' do
      mail_server(Net::SMTPServerBusy, 'later')
      ask
      send_letters
      expect(letters).to be_empty

      mail_server_takes_letters
      send_letters

      open_link(link_in(letters.sole))
      expect(response).to have_http_status(:ok)
      expect(alarms).to be_empty
    end

    it 'alarms at once and does not go again when the server refuses it for good' do
      mail_server(Net::SMTPFatalError, "550 5.1.1 <#{email}> unknown here")

      log = logged { answer }

      expect(next_attempt).to be_nil
      expect(alarms).to contain_exactly(a_string_including('Net::SMTPFatalError'))
      expect(log).to include("[inclamo sign-up] outcome: letter_refused\n")
      expect_nothing_personal(log)
    end

    it 'alarms once in an hour, whichever way it failed and for whom' do
      mail_server(Net::SMTPFatalError, 'no')
      %w[alex@example.test sam@example.test].each { |address| answer(address) }
      mail_server(Net::OpenTimeout, 'no answer')
      ask('kim@example.test')
      6.times { send_letters }

      expect(alarms.size).to eq(1)
      expect(Redis::Alfred.ttl(key)).to be_between(59.minutes.to_i, 1.hour.to_i)
    end
  end

  it 'is given nothing personal, so nothing of it is in the queue or its log' do
    log = logged { ask }

    waiting = enqueued_jobs.find { |job| job[:job] == described_class }
    [log, waiting[:args].to_s].each { |text| expect(text).not_to match(/alex|example\.com/) }
  end
end
