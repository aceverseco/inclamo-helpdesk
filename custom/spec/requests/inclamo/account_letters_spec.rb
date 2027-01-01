# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')
require Rails.root.join('custom/spec/support/website_accounts_not_migrated')

# How many letters one account has in a day (Inclamo::AccountLetters), by every
# way there is to have one sent with the installation's sender.
RSpec.describe 'The letters of an account', type: :request do
  include ActiveJob::TestHelper

  include_context 'with the app told of website accounts'

  let(:account) { website_account(website_url: nil, name: 'Example Shop') }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:conversation) { create(:conversation, account: account) }
  let(:visitor) { visitor_in(account) }
  let(:words) { 'The daily email limit for this account has been reached' }

  around do |example|
    previous = ActionMailer::Base.delivery_method
    # The mailer of the invitations has one of its own.
    mailers = [ActionMailer::Base, Inclamo::WebsiteSignUp::Mailer]
    mailers.each { |mailer| mailer.delivery_method = :test }
    with_modified_env(SMTP_ADDRESS: 'mail.example.test', MAILER_SENDER_EMAIL: 'hello@example.test',
                      INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '2', INCLAMO_ACCOUNT_DAILY_LETTERS: nil) do
      example.run
    end
  ensure
    mailers.each { |mailer| mailer.delivery_method = previous }
  end

  # Midday, so an example is within one day.
  before do
    travel_to(Time.now.utc.beginning_of_day + 12.hours)
    [admin, conversation]
    ActionMailer::Base.deliveries.clear
  end

  after do
    Current.reset
    Account.ids.each { |id| forget(id) }
    %w[INCLAMO_INVITATION_LETTERS INCLAMO_NEW_ADDRESS_LETTERS INCLAMO_VISITOR_TRANSCRIPT INCLAMO_VISITOR_NETWORK
       INCLAMO_NETWORK_ADDRESSES].each do |name|
      Redis::Alfred.scan_each(match: "#{name}::*") { |key| Redis::Alfred.delete(key) }
    end
  end

  def forget(id)
    Redis::Alfred.delete(format(Redis::Alfred::ACCOUNT_OUTBOUND_EMAIL_COUNT_KEY, account_id: id, date: Time.zone.today.to_s))
    Redis::Alfred.delete(format(Inclamo::OperatorAlarm::KEY, reason: "account_letters:#{id}"))
    Redis::Alfred.delete(Inclamo::AccountLetters::Kinds.key(id))
    Conversation.where(account_id: id).ids.each { |one| Redis::Alfred.delete(format(Inclamo::AccountLetters::Receivers::TOLD, conversation_id: one)) }
  end

  # The mailers' and the alarms' jobs run afterwards; no other does.
  def with_letters
    yield
    perform_enqueued_jobs(only: [ActionMailer::MailDeliveryJob, Inclamo::AccountLetters::AlarmJob, Inclamo::Invitation::LetterJob])
  end

  def receivers
    ActionMailer::Base.deliveries.flat_map { |letter| [letter.to, letter.cc, letter.bcc].flatten.compact }
  end

  def call(verb, path, params, person: admin)
    with_letters { public_send(verb, path, params: params, headers: person&.create_new_auth_token, as: :json) }
    response.status
  end

  def transcript(to, of: conversation)
    call(:post, "/api/v1/accounts/#{of.account_id}/conversations/#{of.display_id}/transcript", { email: to }, person: of.account.administrators.first)
  end

  # A visitor of the account's website, in a chat of their own.
  def visitor_in(account)
    create(:conversation, account: account, inbox: create(:channel_widget, account: account).inbox)
  end

  # The visitor asks in the chat for its transcript.
  def ask_as(visitor, address: '203.0.113.9')
    token = Widget::TokenService.new(payload: { source_id: visitor.contact_inbox.source_id, inbox_id: visitor.inbox_id }).generate_token
    with_letters do
      post '/api/v1/widget/conversations/transcript', params: { website_token: visitor.inbox.channel.website_token }, as: :json,
                                                      headers: { 'X-Auth-Token' => token, 'REMOTE_ADDR' => address }
    end
    response.status
  end

  def use_up(account)
    account.reserve_email_send_capacity(account.email_rate_limit - account.emails_sent_today, kind: 'answers')
  end

  describe 'how many there are' do
    let(:store) { create(:account) }
    let(:of_store) { create(:user, account: store, role: :administrator) && create(:conversation, account: store) }

    it 'is the operator\'s number for an account that belongs to a website, and then no other goes' do
      expect(%w[a@one.example b@two.example c@three.example].map { |to| transcript(to) }).to eq([200, 200, 429])

      expect(receivers).to eq(%w[a@one.example b@two.example])
      expect(account.emails_sent_today).to eq(2)
      travel_to(1.day.from_now) { expect(Account.find(account.id).inclamo_letter_left?).to be(true) }
    end

    it 'is 50 when the operator set no number, or none that can be read' do
      numbers = [nil, '', '0', '-1', 'many'].map do |value|
        with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: value) { account.email_rate_limit }
      end
      expect(numbers).to all(eq(50))
    end

    it 'is the account\'s own where its limits name one' do
      { 3 => 3, '4' => 4, 0 => 0, -1 => 2, 'many' => 2, nil => 2 }.each do |own, number|
        account.update!(limits: { 'agents' => 5, 'emails' => own })
        expect(account.email_rate_limit).to eq(number), own.inspect
      end
      account.update_column(:limits, 'many') # rubocop:disable Rails/SkipsModelValidations
      expect(account.reload.email_rate_limit).to eq(2)
    end

    it 'is no number for a store\'s account, whatever Chatwoot\'s own setting says' do
      InstallationConfig.find_or_initialize_by(name: 'ACCOUNT_EMAILS_LIMIT').update!(value: 1)
      GlobalConfig.clear_cache

      expect(%w[a@one.example b@two.example c@three.example].map { |to| transcript(to, of: of_store) }).to all(eq(200))
      expect(store.reserve_email_send_capacity(1000)).to be(true)
      expect(lines).to be_empty
    ensure
      GlobalConfig.clear_cache
    end

    it 'is a number for a store\'s account that its limits or the operator\'s setting for all name' do
      with_modified_env(INCLAMO_ACCOUNT_DAILY_LETTERS: '1') do
        expect(%w[a@one.example b@two.example].map { |to| transcript(to, of: of_store) }).to eq([200, 429])
        expect(account.email_rate_limit).to eq(2)
      end
      store.update!(limits: { 'emails' => 2 })
      expect(%w[c@three.example d@four.example].map { |to| transcript(to, of: of_store) }).to eq([200, 429])
    end

    context 'when a new image runs before its migrations' do
      include_context 'without the table of website accounts'

      let(:account) { store }

      it 'is no number for a store\'s account still' do
        expect(transcript('a@one.example', of: of_store)).to eq(200)
      end
    end

    it 'is no number where no store app works with the helpdesk' do
      account.update!(limits: { 'emails' => 1 })

      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil, INCLAMO_ACCOUNT_DAILY_LETTERS: '1') do
        expect(%w[a@one.example b@two.example c@three.example].map { |to| transcript(to) }).to all(eq(200))
      end
    end

    it 'is none for a suspended account that had some' do
      account.update!(status: :suspended)
      store.update!(status: :suspended)

      expect([account, store].map(&:reserve_email_send_capacity)).to eq([false, true])
      expect(lines).to be_empty
    end
  end

  describe 'the operator' do
    it 'is told once a day of an account that used its letters up, without a word of whose it is' do
      use_up(account)
      3.times { transcript('a@one.example') }

      expect(lines.size).to eq(1)
      expect(lines.first).to include("Account #{account.id} on helpdesk.example.test has reached its limit of letters for today",
                                     'It has 2 a day: 2 at most for answers to visitors, and 2 at most for all others.',
                                     'Look at what it sent before you suspend it or give it more',
                                     "#{ProvisioningRequests::HELPDESK_URL}/super_admin/accounts/#{account.id}")
      expect(lines.first).not_to include(admin.email, 'Example Shop')

      travel_to(1.day.from_now) do
        # The key of the day before is Redis's to forget, by its own clock.
        forget(account.id)
        use_up(account = Account.find(self.account.id))
        with_letters { account.inclamo_letter_left? }
        expect(lines.size).to eq(2)
        forget(account.id)
      end
    end

    it 'is told what the letters were' do
      with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '10') do
        visitor.contact.update!(email: 'v@one.example')
        ask_as(visitor)
        transcript('a@one.example, b@two.example, c@three.example')
        call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })
        portal = create(:portal, account: account, custom_domain: 'help.site.example')
        call(:post, "/api/v1/accounts/#{account.id}/portals/#{portal.slug}/send_instructions", { email: 'it@one.example' })
        account.reserve_email_send_capacity(2)
        # The mail server took this one at the second attempt.
        account.give_back_email_send_capacity(1, kind: 'invitations')
        account.reserve_email_send_capacity(1)
        account.reserve_email_send_capacity(1, kind: 'answers')
        transcript('d@four.example')
      end

      expect(lines.sole).to include('Sent today: 4 transcripts (1 asked for by visitors), 1 answers to visitors, ' \
                                    '4 invitations and letters to new addresses. Look at what it sent')
    end

    it 'is told of a refused invitation, whose transaction is undone' do
      use_up(account)
      call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })

      expect(lines.size).to eq(1)
    end
  end

  describe 'one letter to several people' do
    it 'counts as one for each of them, and goes to nobody where there are too few' do
      expect(transcript('a@one.example, b@two.example, c@three.example')).to eq(200)
      expect(receivers).to be_empty

      forget(account.id)
      expect(transcript('a@one.example, b@two.example')).to eq(200)
      expect(receivers).to eq(%w[a@one.example b@two.example])
      expect(account.emails_sent_today).to eq(2)
    end

    it 'counts the copies of an answer that goes on by e-mail' do
      answer = create(:message, conversation: conversation, account: account, message_type: :outgoing,
                                content_attributes: { cc_emails: ['a@one.example'], bcc_emails: %w[b@two.example c@three.example] })
      summary = -> { ConversationReplyMailer.with(account: account).reply_with_summary(conversation, answer.id).deliver_now }

      summary.call
      expect(receivers).to be_empty

      account.update!(limits: { 'emails' => 4 })
      summary.call
      expect(receivers).to contain_exactly(conversation.contact.email, 'a@one.example', 'b@two.example', 'c@three.example')
      expect(Account.find(account.id).emails_sent_today).to eq(4)
    end

    it 'counts once when the mail server takes it at the second attempt' do
      answers = [-> { raise Errno::ECONNREFUSED }]
      allow(ActionMailer::Base.deliveries).to receive(:<<).and_wrap_original do |take, letter|
        answers.shift&.call
        take.call(letter)
      end
      letter = ConversationReplyMailer.with(account: account).conversation_transcript(conversation, 'a@one.example, b@two.example')

      expect { letter.deliver_now }.to raise_error(Errno::ECONNREFUSED)
      expect(account.emails_sent_today).to eq(0)
      letter.deliver_now
      expect([receivers, account.emails_sent_today]).to eq([%w[a@one.example b@two.example], 2])
    end
  end

  describe 'a transcript that a visitor asks for' do
    around { |example| with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '50') { example.run } }

    it 'goes once an hour for one conversation' do
      expect(Array.new(3) { ask_as(visitor) }).to eq([200, 429, 429])
      expect(receivers).to eq([visitor.contact.email])

      asked = format(Inclamo::AccountLetters::VisitorTranscripts::ASKED, conversation_id: visitor.id)
      expect(Redis::Alfred.ttl(asked)).to be_between(1, 1.hour.to_i)
      Redis::Alfred.delete(asked)
      expect(ask_as(visitor)).to eq(200)
    end

    it 'takes a tenth of the day\'s letters at most, however many ask, and leaves the others to the account' do
      expect(Array.new(8) { ask_as(visitor_in(account)) }).to eq([*Array.new(5, 200), 429, 429, 429])

      expect([receivers.size, account.emails_sent_today]).to eq([5, 5])
      expect(transcript('a@one.example')).to eq(200)
      expect(call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })).to eq(202)
      expect(lines).to be_empty
    end

    it 'is refused when the account has no letter left' do
      account.reserve_email_send_capacity(40)

      expect([ask_as(visitor), receivers, lines.size]).to eq([429, [], 1])
    end

    it 'counts for nobody who left no address' do
      visitor.contact.update!(email: nil)
      expect([ask_as(visitor), receivers]).to eq([200, []])

      visitor.contact.update!(email: 'v@one.example')
      expect(ask_as(visitor)).to eq(200)
    end

    it 'is asked for as often as Chatwoot lets them where the account has no number' do
      store = visitor_in(create(:account))

      expect(Array.new(3) { ask_as(store) }).to all(eq(200))
    end

    describe 'by many addresses of one visitor' do
      around do |example|
        previous = [Rack::Attack.enabled, Rack::Attack.cache.store]
        Rack::Attack.enabled = true
        Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
        example.run
      ensure
        Rack::Attack.enabled, Rack::Attack.cache.store = previous
      end

      before { account.update!(limits: { 'emails' => 100 }) }

      def by_addresses(network = '2001:db8:1:1')
        Array.new(6) { |number| ask_as(visitor_in(account), address: "#{network}::#{number + 1}") }
      end

      it 'counts for their network, by Chatwoot\'s number of an hour' do
        expect(by_addresses).to eq([*Array.new(5, 200), 429])
        expect(ask_as(visitor_in(account), address: '2001:db8:1:2::1')).to eq(200)
      end

      it 'counts for each address where no store app works with the helpdesk' do
        with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { expect(by_addresses).to all(eq(200)) }
      end
    end
  end

  describe 'an answer in the chat of a website' do
    let(:account) { website_account(name: 'Example Shop') }
    let(:conversation) { visitor }
    let(:note) do
      'This answer was not sent by email: the daily email limit for this account has been reached. ' \
        'Until tomorrow (UTC) the visitor sees answers only in the chat.'
    end

    def visitor
      create(:conversation, account: account, inbox: account.inboxes.first)
    end

    # The agent answers; the letter is due two minutes later, and `meanwhile`
    # is what happens before that.
    def answer(to = conversation, &meanwhile)
      path = "/api/v1/accounts/#{account.id}/conversations/#{to.display_id}/messages"
      post path, params: { content: 'Tomorrow at ten' }, headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      perform_enqueued_jobs(only: SendReplyJob)
      meanwhile&.call
      [ConversationReplyEmailJob, ActionMailer::MailDeliveryJob, Inclamo::AccountLetters::AlarmJob].each { |job| perform_enqueued_jobs(only: job) }
    end

    def notes(of = conversation)
      of.messages.where(private: true).pluck(:content)
    end

    it 'costs nothing when the visitor has read it there' do
      5.times { answer { conversation.update!(contact_last_seen_at: 1.second.from_now) } }

      expect([receivers, account.emails_sent_today, notes, lines]).to eq([[], 0, [], []])
      expect(transcript('a@one.example')).to eq(200)
    end

    it 'counts one when it goes by e-mail to a visitor who left' do
      answer

      expect([receivers, account.emails_sent_today, notes]).to eq([[conversation.contact.email], 1, []])
    end

    it 'says to the team, once a day in one conversation, that it did not go by e-mail' do
      use_up(account)
      other = visitor
      3.times { answer }
      answer(other)

      expect([receivers, notes, notes(other)]).to eq([[], [note], [note]])
      expect(conversation.messages.find_by(private: true).sender).to be_nil

      travel_to(1.day.from_now) do
        # The keys of the day before are Redis's to forget, by its own clock.
        forget(account.id)
        use_up(Account.find(account.id))
        answer
        expect(notes).to eq([note, note])
        forget(account.id)
      end
    end

    it 'says so too when the letters ran out while it waited' do
      answer { use_up(account) }

      expect([receivers, notes]).to eq([[], [note]])
    end

    it 'says nothing to the team of a visitor who has read it in the chat' do
      use_up(account)
      answer { conversation.update!(contact_last_seen_at: 1.second.from_now) }

      expect(notes).to be_empty
    end

    it 'says it in the account\'s language' do
      account.update!(locale: 'uk')
      use_up(account)
      answer

      expect(notes).to eq(['Цю відповідь не надіслано електронною поштою: денний ліміт листів цього акаунта вичерпано. ' \
                           'До завтра (UTC) відвідувач бачить відповіді лише в чаті.'])
    end

    describe 'while the installation has no domain for such letters' do
      let(:note) do
        'This answer was not sent by email: this helpdesk has no email set up for answers from the chat. The visitor sees answers only in the chat.'
      end

      around { |example| with_modified_env(MAILER_INBOUND_EMAIL_DOMAIN: nil) { example.run } }

      before { account.update!(domain: nil) }

      it 'says to the team, once in one conversation, that none goes by e-mail' do
        other = visitor
        2.times { answer }
        answer(other)
        travel_to(1.day.from_now) { answer }

        expect([receivers, notes, notes(other)]).to eq([[], [note], [note]])
        expect([account.emails_sent_today, lines]).to eq([0, []])
      end

      it 'says it in the account\'s language, and nothing of a visitor who has read the answer in the chat' do
        account.update!(locale: 'uk')
        answer { conversation.update!(contact_last_seen_at: 1.second.from_now) }
        expect(notes).to be_empty

        conversation.update!(contact_last_seen_at: nil)
        answer
        expect(notes).to eq(['Цю відповідь не надіслано електронною поштою: у цьому хелпдеску не налаштовано пошту для відповідей із чату. ' \
                             'Відвідувач бачить відповіді лише в чаті.'])
      end

      it 'sends it once there is one, of the installation or of the account' do
        with_modified_env(MAILER_INBOUND_EMAIL_DOMAIN: 'helpdesk.example.test') { answer }
        account.update!(domain: 'site.example')
        answer

        expect([receivers, notes]).to eq([[conversation.contact.email] * 2, []])
      end

      it 'says nothing where the account has no number of letters, as Chatwoot does' do
        with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) do
          expect { answer }.to raise_error(StandardError, 'Channel email domain not present.')
        end
        expect(notes).to be_empty
      end
    end

    it 'has the last fifth of the day\'s letters, which nothing else gets' do
      with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '10') do
        expect(Array.new(9) { |number| transcript("a#{number}@one.example") }).to eq([*Array.new(8, 200), 429])
        expect(call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })).to eq(429)
        ActionMailer::Base.deliveries.clear

        2.times { answer }
        expect([receivers.size, account.emails_sent_today, notes]).to eq([2, 10, []])
        answer
        expect([receivers.size, account.emails_sent_today, notes]).to eq([2, 10, [note]])
      end
    end

    it 'cannot take the last fifth, which is for invitations and new addresses' do
      with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '10') do
        visitors = Array.new(9) { visitor }
        visitors.each { |one| answer(one) }
        expect([receivers.size, notes(visitors[7]), notes(visitors[8])]).to eq([8, [], [note]])

        expect(call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })).to eq(202)
        expect(call(:put, '/api/v1/profile', { profile: { email: 'a@one.example' } })).to eq(200)
        expect([account.emails_sent_today, transcript('b@two.example')]).to eq([10, 429])
        expect(lines.sole).to include('It has 10 a day: 8 at most for answers to visitors, and 8 at most for all others.',
                                      '8 answers to visitors, 0 invitations', 'many answers can be one visitor\'s doing')
      end
    end

    describe 'to visitors of one network' do
      let(:words_of_one_network) do
        'This answer was not sent by email: visitors from this network have had letters to as many addresses as they may in a day. ' \
          'Until tomorrow (UTC) the visitor sees answers only in the chat.'
      end

      around { |example| with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '50') { example.run } }

      # A visitor's chat in the widget, with the e-mail they entered.
      def chat_from(address, email = "#{SecureRandom.hex(4)}@one.example")
        contact_inbox = create(:contact_inbox, inbox: account.inboxes.first, contact: create(:contact, account: account, email: nil))
        write_in(contact_inbox, address, '/api/v1/widget/conversations', contact: { name: 'Pat', email: email })
        contact_inbox.conversations.sole
      end

      def write_in(contact_inbox, address, path, **more)
        token = Widget::TokenService.new(payload: { source_id: contact_inbox.source_id, inbox_id: contact_inbox.inbox_id }).generate_token
        post path, params: { website_token: contact_inbox.inbox.channel.website_token, message: { content: 'Hello?' }, **more }, as: :json,
                   headers: { 'X-Auth-Token' => token, 'REMOTE_ADDR' => address }
        expect(response).to have_http_status(:ok)
      end

      it 'go to a tenth of the day\'s number of addresses at most, however many the visitor enters, and the others go on' do
        chats = Array.new(8) { |number| chat_from("2001:db8:1:1::#{number + 1}") }
        chats.each { |chat| answer(chat) }

        expect(receivers).to eq(chats.first(5).map { |chat| chat.contact.email })
        expect(chats.flat_map { |chat| notes(chat) }).to eq([words_of_one_network] * 3)
        other = chat_from('2001:db8:1:2::1')
        answer(other)
        expect([receivers.last, account.emails_sent_today, lines]).to eq([other.contact.email, 6, []])
      end

      it 'go to one customer as often as they are answered, also when the network has had all its addresses' do
        customer = chat_from('198.51.100.7', 'Pat@one.example')
        8.times { answer(customer) }
        expect([receivers, account.emails_sent_today, notes(customer)]).to eq([['pat@one.example'] * 8, 8, []])

        chats = Array.new(5) { chat_from('198.51.100.7') }
        chats.each { |chat| answer(chat) }
        expect(notes(chats.last)).to eq([words_of_one_network])
        again = chat_from('198.51.100.7', 'pat@one.example')
        [customer, again].each { |chat| answer(chat) }
        expect([receivers.last(2), notes(again)]).to eq([['pat@one.example'] * 2, []])
      end

      it 'are counted with the transcripts the visitor asks for' do
        chats = Array.new(6) { chat_from('198.51.100.7') }
        expect(chats.first(2).map { |chat| ask_as(chat, address: '198.51.100.7') }).to eq([200, 200])
        chats.last(4).each { |chat| answer(chat) }

        expect([receivers.size, notes(chats.last)]).to eq([5, [words_of_one_network]])
        expect(ask_as(chats.last, address: '198.51.100.7')).to eq(429)
        expect(ask_as(chats[2], address: '198.51.100.7')).to eq(200)
        expect(ask_as(chats[3], address: '203.0.113.9')).to eq(200)
      end

      it 'count for the network the visitor wrote from last' do
        chat = chat_from('198.51.100.7')
        5.times { answer(chat_from('203.0.113.9')) }
        write_in(chat.contact_inbox, '203.0.113.9', '/api/v1/widget/messages')
        answer(chat)

        expect([receivers.size, notes(chat)]).to eq([5, [words_of_one_network]])
      end

      it 'count once when the mail server takes one at a later attempt' do
        account.update!(limits: { 'emails' => 10 })
        chat = chat_from('198.51.100.7')
        message = create(:message, conversation: chat, account: account, message_type: :outgoing)
        letter = ConversationReplyMailer.with(account: account).reply_with_summary(chat, message.id)
        refused = true
        allow(ActionMailer::Base.deliveries).to receive(:<<).and_wrap_original do |take, one|
          refused ? raise(Errno::ECONNREFUSED) : take.call(one)
        end

        expect { letter.deliver_now }.to raise_error(Errno::ECONNREFUSED)
        refused = false
        letter.deliver_now
        expect([receivers, account.emails_sent_today]).to eq([[chat.contact.email], 1])
      end

      it 'are known by digests alone, of the network for a week and of the addresses for a day' do
        chat = chat_from('198.51.100.7')
        answer(chat)

        network = "INCLAMO_VISITOR_NETWORK::#{chat.id}"
        digest = Redis::Alfred.get(network)
        addresses = "INCLAMO_NETWORK_ADDRESSES::#{account.id}::#{digest}::#{Time.zone.today}"
        expect(Redis::Alfred.scan_each(match: 'INCLAMO_*NETWORK*')).to contain_exactly(network, addresses)
        expect([digest, *Redis::Alfred.with { |redis| redis.smembers(addresses) }]).to match([/\A\h{64}\z/, /\A\h{64}\z/])
        expect([network, addresses].map { |key| Redis::Alfred.ttl(key) }).to match([be_between(2.days, 1.week), be_between(1, 1.day)])
      end

      it 'are not counted where the account has no number' do
        with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { 6.times { answer(chat_from('198.51.100.7')) } }

        expect(receivers.size).to eq(6)
        expect(Redis::Alfred.scan_each(match: 'INCLAMO_*NETWORK*').to_a).to eq([])
      end
    end

    it 'is sent and counted as Chatwoot does where the account has no number' do
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) do
        3.times { answer }

        expect([receivers.size, account.emails_sent_today, notes]).to eq([3, 3, []])
      end
    end
  end

  describe 'an answer from an inbox of e-mail' do
    let(:channel) { create(:channel_email, account: account) }
    let(:conversation) { create(:conversation, account: account, inbox: channel.inbox) }

    def answer
      message = create(:message, conversation: conversation, account: account, message_type: :outgoing)
      Email::SendOnEmailService.new(message: message).perform
      message.reload
    end

    it 'counts, and one that is refused shows Chatwoot\'s words' do
      expect([answer, answer].map(&:status)).to eq(%w[sent sent])

      refused = answer
      expect([refused.status, refused.external_error]).to eq(['failed', words])
      expect(receivers.size).to eq(2)
    end

    it 'does not count where the inbox has a mail server of its own' do
      channel.update!(smtp_enabled: true, smtp_address: 'mail.shop.example', smtp_port: 587, smtp_login: 'shop', smtp_password: 'shop')
      allow_any_instance_of(Mail::Message).to(receive(:deliver) { |mail| mail }) # rubocop:disable RSpec/AnyInstance

      expect(Array.new(3) { answer }.map(&:status)).to all(eq('sent'))
      expect(account.emails_sent_today).to eq(0)
    end
  end

  describe 'an invitation' do
    def invite(email)
      call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: email, role: 'agent' })
    end

    it 'counts once, and one that is refused answers with Chatwoot\'s words and asks nobody' do
      expect([invite('a@one.example'), account.emails_sent_today]).to eq([202, 1])
      expect([invite('b@two.example'), account.emails_sent_today]).to eq([202, 2])

      expect(invite('c@three.example')).to eq(429)
      expect(response.parsed_body).to eq('error' => words)
      expect(Inclamo::Invitation.exists?(email: 'c@three.example')).to be(false)
      expect(receivers).to eq(%w[a@one.example b@two.example])
    end

    it 'is refused in the account\'s language' do
      account.update!(locale: 'uk')
      use_up(account)

      expect(invite('a@one.example')).to eq(429)
      expect(response.parsed_body).to eq('error' => 'Денний ліміт листів цього акаунта вичерпано')
    end

    it 'of Chatwoot\'s, from before people were asked first, counts each time it is asked for again, by whichever way, and is then sent no more' do
      expect(with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { invite('a@one.example') }).to eq(200)
      expect(call(:post, '/resend_confirmation', { email: 'a@one.example' }, person: nil)).to eq(200)
      expect(call(:post, '/auth/password', { email: 'a@one.example' }, person: nil)).to eq(200)
      expect([receivers.size, account.emails_sent_today]).to eq([3, 2])

      expect(call(:post, '/resend_confirmation', { email: 'a@one.example' }, person: nil)).to eq(200)
      expect(call(:post, '/auth/password', { email: 'a@one.example' }, person: nil)).to eq(200)
      expect(receivers.size).to eq(3)
    end

    it 'keeps no letter for a new password from anybody who confirmed their address' do
      use_up(account)

      expect(call(:post, '/auth/password', { email: admin.email }, person: nil)).to eq(200)
      expect(receivers).to eq([admin.email])
      expect(account.emails_sent_today).to eq(2)
    end
  end

  describe 'a new address of a person' do
    def move(to, person: admin)
      call(:put, '/api/v1/profile', { profile: { email: to } }, person: person)
    end

    it 'counts for the letter to it, and one that is refused answers with Chatwoot\'s words and changes nothing' do
      expect([move('a@one.example'), move('b@two.example')]).to eq([200, 200])
      expect(receivers).to eq(%w[a@one.example b@two.example])

      expect(move('c@three.example')).to eq(422)
      expect(response.parsed_body['message']).to eq(words)
      expect(admin.reload.unconfirmed_email).to eq('b@two.example')
      expect(receivers.size).to eq(2)
    end

    it 'is refused after three letters to one mailbox in an hour, whoever asks and however it is spelled' do
      with_modified_env(INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '50') do
        other = create(:user, account: create(:account), role: :administrator)
        spellings = %w[a.b@gmail.com ab@gmail.com ab+shop@gmail.com]
        expect(spellings.map { |to| move(to) } + [move('ab@gmail.com', person: other)]).to eq([200, 200, 200, 422])

        expect(response.parsed_body['message']).to eq('Too many letters were sent to this address within the last hour. Try again in an hour.')
        expect([receivers, other.reload.unconfirmed_email]).to eq([spellings, nil])
        expect(move('c@three.example', person: other)).to eq(200)
        # The operator's change is theirs.
        expect(User.find(other.id).tap(&:skip_reconfirmation!).update(email: 'ab@gmail.com')).to be(true)
      end
    end

    it 'is refused in the account\'s language' do
      account.update!(locale: 'uk')
      Array.new(3) { create(:user, account: create(:account)) }.each { |other| move('a@one.example', person: other) }
      expect([move('a@one.example'), response.parsed_body['message']])
        .to eq([422, 'За останню годину на цю адресу надіслано забагато листів. Спробуйте ще раз за годину.'])

      use_up(account)
      expect([move('b@two.example'), response.parsed_body['message']]).to eq([422, 'Денний ліміт листів цього акаунта вичерпано'])
    end

    it 'is asked for as often as Chatwoot lets them where no store app works with the helpdesk' do
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { expect(Array.new(5) { move('a@one.example') }).to all(eq(200)) }
    end

    it 'is refused to nobody who changes something else, and is confirmed when the letters are used up' do
      move('a@one.example')
      use_up(account)

      expect(call(:put, '/api/v1/profile', { profile: { display_name: 'Sam' } })).to eq(200)
      expect(admin.reload.confirm(by: admin)).to be(true)
      expect(admin.reload.email).to eq('a@one.example')
    end

    it 'is refused to nobody who is in an account without a number too' do
      create(:account_user, user: admin, account: create(:account))

      expect(%w[a@one.example b@two.example c@three.example d@four.example].map { |to| move(to) }).to all(eq(200))
      expect(receivers.size).to eq(4)
    end
  end

  describe 'the letter with a help center\'s DNS record' do
    let(:portal) { create(:portal, account: account, custom_domain: 'help.site.example') }

    def instructions(to)
      call(:post, "/api/v1/accounts/#{account.id}/portals/#{portal.slug}/send_instructions", { email: to })
    end

    it 'counts, and one that is refused answers with Chatwoot\'s words' do
      expect([instructions('a@one.example'), instructions('nobody'), instructions('b@two.example')]).to eq([200, 422, 200])

      expect(instructions('c@three.example')).to eq(429)
      expect(response.parsed_body).to eq('error' => words)
      expect(receivers).to eq(%w[a@one.example b@two.example])
    end
  end

  describe 'the notices to an account\'s own people' do
    # An administrator whom somebody added and who never confirmed the address.
    let!(:stranger) { create(:user, account: account, role: :administrator, confirmed_at: nil, skip_confirmation: false) }

    # Of a mailer, such as that of a disconnected channel.
    def notice(mailer, name, *)
      with_letters { "AdministratorNotifications::#{mailer}Mailer".constantize.with(account: account).public_send(name, *).deliver_later }
    end

    def import
      data = create(:data_import, account: account)
      with_letters { DataImportJob.perform_now(data) }
    end

    def letter_of_a_rule(people)
      team = create(:team, account: account)
      people.each { |person| create(:team_member, team: team, user: person) }
      letter = { action_name: 'send_email_to_team', action_params: [{ message: 'Words', team_ids: [team.id] }] }
      rule = create(:automation_rule, account: account, actions: [letter])
      AutomationRules::ActionService.new(rule, account, conversation).perform
    end

    # The letter that asks the stranger to confirm the address.
    before { clear_enqueued_jobs }

    # What Chatwoot does for a conversation that is assigned, once the push had its time.
    def assignment(person)
      notified = create(:notification, account: account, user: person, primary_actor: conversation, notification_type: 'conversation_assignment')
      with_letters { Notification::EmailNotificationService.new(notification: notified).perform }
    end

    # One of each kind.
    def every_notice
      import
      notice('IntegrationsNotification', :slack_disconnect)
      notice('ChannelNotifications', :facebook_disconnect, conversation.inbox)
      notice('AccountNotification', :automation_rule_disabled, create(:automation_rule, account: account))
      letter_of_a_rule([stranger, admin])
      [stranger, admin].each { |person| assignment(person) }
    end

    it 'are none of its letters of the day, and go to those only who confirmed their address' do
      every_notice
      expect([receivers, account.emails_sent_today]).to eq([[admin.email] * 6, 0])

      use_up(account)
      every_notice
      expect([receivers, account.emails_sent_today, lines]).to eq([[admin.email] * 12, 2, []])
    end

    it 'go to nobody who is not in the account' do
      somebody = create(:user)
      letter_of_a_rule([somebody, admin])

      expect(receivers).to eq([admin.email])
    end

    it 'leave room for an invitation and an answer, however many conversations a visitor has handed over' do
      50.times { assignment(admin) }

      expect(call(:post, "/api/v1/accounts/#{account.id}/agents", { name: 'Sam', email: 'sam@one.example', role: 'agent' })).to eq(202)
      expect([receivers.size, account.reserve_email_send_capacity(1, kind: 'answers'), lines]).to eq([51, true, []])
    end

    it 'go to nobody while nobody confirmed' do
      admin.update!(confirmed_at: nil)
      every_notice

      expect(receivers).to be_empty
    end

    it 'go to nobody of a suspended account that has a number, but the file of an export does to whoever asked for it' do
      account.update!(status: :suspended)
      every_notice
      expect(receivers).to be_empty

      notice('AccountNotification', :contact_export_complete, 'https://helpdesk.example.test/file', admin.email)
      expect([receivers, account.emails_sent_today]).to eq([[admin.email], 0])
    end

    it 'are Chatwoot\'s own where no store app works with the helpdesk' do
      with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) do
        3.times { import }
        letter_of_a_rule([stranger])
      end

      expect(receivers).to match_array(([admin.email, stranger.email] * 3) + [stranger.email])
    end
  end
end
