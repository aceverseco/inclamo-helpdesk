# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# On a hosted installation anybody can have an account and add whom they like to
# it (Chatwoot's Api::V1::Accounts::AgentsController). What an account decides
# for its members must reach nobody who did not say yes to it
# (Inclamo::Invitation, capability account-invitation).
RSpec.describe 'Adding a person to an account', type: :request do
  include_context 'with invitations'

  # The merchant of a store, who has a user and an account; and somebody who
  # made an account for themselves.
  let(:store) { store_account }
  let(:merchant) { store.administrators.sole }
  let(:own) { self_made_account('mallory@example.test') }
  let(:mallory) { own.administrators.sole }

  before { GlobalConfig.clear_cache }
  after { GlobalConfig.clear_cache }

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  describe 'by the administrator of a self-made account' do
    it 'keeps the person out of the account and of what it asks of its members' do
      before = stored(merchant)
      add_agent(own, merchant.email)
      own.update!(enforce_mfa: true)

      expect(member?(own, merchant)).to be(false)
      expect(merchant.reload).not_to be_mfa_enforced
      expect(stored(merchant)).to eq(before)
      ask_entry(staff: { email: merchant.email })
      expect(response).to have_http_status(:ok)
      open_entry(entry_url)
      expect(dashboard_session).to be_present
    end

    it 'cannot rename the person, who is no agent of theirs' do
      add_agent(own, merchant.email)

      expect(change_agent(own, merchant, by: mallory, name: 'Call +1 555 0100')).to have_http_status(:not_found)
      expect(merchant.reload.name).to eq('Store Owner')
    end

    it 'is told that the person is invited, and nothing else of them' do
      expect(add_agent(own, merchant.email)).to have_http_status(:accepted)

      expect(response.parsed_body).to eq('invitation' => 'sent', 'message' => InvitationRequests::SENT)
      expect(response.body).not_to include('Store Owner', merchant.id.to_s)
      get "/api/v1/accounts/#{own.id}/agents", headers: mallory.create_new_auth_token
      expect(response.parsed_body.pluck('email')).to eq(['mallory@example.test'])
    end

    it 'adds none of several at once, and asks each' do
      emails = [merchant.email, 'new@example.test', member(store, 'sam@example.test').email]

      expect(add_agents(own, emails)).to have_http_status(:ok)

      expect(own.users.pluck(:email)).to eq(['mallory@example.test'])
      expect(User.from_email('new@example.test')).to be_nil
      send_invitations
      expect(emails.map { |email| letters(email).size }).to eq([1, 1, 1])
    end
  end

  # The stranger is first, and the person is nobody here yet.
  describe 'by the administrator of a self-made account, before the person is a user' do
    let(:owner) { 'owner@fancy-shop.test' }
    let(:colleague) { 'kate@fancy-shop.test' }

    def fancy_shop
      provision('fancy-shop.myshopify.com', admin: { email: owner, name: 'Fay Owner' })
      expect(response).to have_http_status(:created)
      provisioned('fancy-shop.myshopify.com').account
    end

    def enters(email)
      ask_entry('fancy-shop.myshopify.com', staff: { email: email })
      expect(response).to have_http_status(:ok), response.body
      open_entry(entry_url)
      expect(dashboard_session).to be_present
    end

    it 'keeps a merchant whose store comes later out of the account, and their way in from the store app open' do
      add_agent(own, owner, name: 'Scam Shop LLC')
      own.update!(enforce_mfa: true)

      account = fancy_shop

      merchant = User.from_email(owner)
      expect(merchant.accounts).to contain_exactly(account)
      expect(merchant).not_to be_mfa_enforced
      expect(merchant.name).to eq('Fay Owner')
      enters(owner)
    end

    it 'keeps a colleague the merchant adds later out of the account, under a name of their own' do
      add_agent(own, colleague, name: 'Scam Shop LLC')
      own.update!(enforce_mfa: true)
      account = fancy_shop

      link = invited(account, colleague)
      say_yes(link, name: 'Kate Colleague', password: 'KatesOwn1!')

      kate = User.from_email(colleague)
      expect(kate).to have_attributes(name: 'Kate Colleague', confirmed?: true)
      expect(kate.accounts).to contain_exactly(account)
      expect(kate).not_to be_mfa_enforced
      enters(colleague)
    end
  end

  it 'answers the same of a person who is a user here and of one who is not' do
    answers = [merchant.email, 'new@example.test'].map do |email|
      add_agent(own, email)
      [response.status, response.parsed_body]
    end

    expect(answers).to all(eq([202, { 'invitation' => 'sent', 'message' => InvitationRequests::SENT }]))
    expect(User.from_email('new@example.test')).to be_nil
    expect(own.users).to contain_exactly(mallory)
  end

  # The settings alone are read: no mail server is asked while a person waits.
  describe 'where no mail can leave the helpdesk' do
    let(:refused) do
      { 'error' => 'No invitation was sent: this helpdesk cannot send email, because mail is not set up in it. ' \
                   'Tell the person who runs the helpdesk.' }
    end

    before { allow(Rails.logger).to receive(:info).and_call_original }

    def without_mail(**settings, &)
      with_modified_env({ ALERT_WEBHOOK_URL: 'https://chat.example.test/hook', **settings }, &)
    end

    [{ SMTP_ADDRESS: nil }, { SMTP_ADDRESS: ' ' }, { MAILER_SENDER_EMAIL: nil }, { MAILER_SENDER_EMAIL: 'Helpdesk' }].each do |settings|
      it "says so in place of \"invited\", of anybody, one by one and several at once (#{settings})" do
        own
        stub_request(:post, 'https://chat.example.test/hook')

        without_mail(**settings) do
          [merchant.email, 'new@example.test'].each do |email|
            expect(add_agent(own, email)).to have_http_status(:service_unavailable)
            expect(response.parsed_body).to eq(refused)
          end
          expect(add_agents(own, %w[new@example.test other@example.test])).to have_http_status(:service_unavailable)
          expect(response.parsed_body).to eq(refused)
        end

        expect([Inclamo::Invitation.count, enqueued_jobs.pluck('job_class') & ['Inclamo::Invitation::LetterJob']]).to eq([0, []])
      end
    end

    it 'says so in the language of the account, and costs none of its letters of the day' do
      own.update!(locale: 'uk')
      without_mail(ALERT_WEBHOOK_URL: nil, SMTP_ADDRESS: nil) { add_agent(own, merchant.email) }

      expect(response.parsed_body['error'])
        .to eq('Запрошення не надіслано: хелпдеск не може надсилати листи, бо в ньому не налаштовано пошту. ' \
               'Повідомте того, хто відповідає за хелпдеск.')
      expect(own.reload.emails_sent_today).to eq(0)
    end

    it 'tells the operator, once a day, and leaves a line for each, without the person' do
      own
      alarm = stub_request(:post, 'https://chat.example.test/hook')
      Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::invitation_no_mail')

      without_mail(SMTP_ADDRESS: nil) { 2.times { add_agent(own, merchant.email) } }

      expect(alarm.with(body: /Invitations on .*: nobody can be invited.*SMTP_ADDRESS/)).to have_been_requested.once
      expect(alarm.with(body: /#{merchant.email}/)).not_to have_been_requested
      expect(Rails.logger).to have_received(:info).with('[inclamo invitation] outcome: no_mail').twice
    ensure
      Redis::Alfred.delete('INCLAMO_OPERATOR_ALARM::invitation_no_mail')
    end

    it 'changes nothing where people are added at once, which is an installation without the store app' do
      administrator = merchant
      without_mail(ALERT_WEBHOOK_URL: nil, SMTP_ADDRESS: nil, INCLAMO_APP_PROVISIONING_SECRET: nil) do
        expect(add_agent(store, 'sam@example.test', by: administrator)).to have_http_status(:ok)
      end
    end
  end

  it 'writes to one mailbox three times in an hour, whoever invites and however the address is spelled' do
    sam = member(store, 'sam@example.test')
    addresses = [sam.email, sam.email, sam.email, sam.email, 'sam+shop@example.test']
    others = Array.new(2) { |number| self_made_account("other#{number}@example.test") }

    [own, *others].each do |account|
      addresses.each do |address|
        expect(add_agent(account, address)).to have_http_status(:accepted)
        send_invitations
      end
    end

    expect(ActionMailer::Base.deliveries.size).to eq(3)
  end

  it 'asks a person who never confirmed the e-mail as it asks anybody, by our letter alone' do
    pending = create(:user, email: 'pending@example.test', skip_confirmation: false)
    before = stored(pending)
    # The letter of their registration, from before.
    clear_enqueued_jobs

    expect(add_agent(own, 'pending@example.test')).to have_http_status(:accepted)
    expect(enqueued_jobs.pluck(:job)).not_to include(ActionMailer::MailDeliveryJob)
    send_invitations

    expect(own.users).to contain_exactly(mallory)
    expect(stored(pending)).to eq(before)
    expect(ActionMailer::Base.deliveries.map(&:subject)).to eq(['You are invited to an account in Inclamo Helpdesk'])
  end

  describe 'who is added at once still' do
    it 'is everybody on an installation without the store app' do
      sam = member(create(:account), 'sam@example.test')
      account = create(:account)
      admin = member(account, 'admin@example.test', role: :administrator)

      with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil do
        expect(add_agent(account, sam.email, by: admin)).to have_http_status(:ok)
        expect(change_agent(account, sam, by: admin, name: 'Another Name')).to have_http_status(:ok)
      end

      expect(member?(account, sam)).to be(true)
      expect(sam.reload.name).to eq('Another Name')
      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
    end

    it 'is a person new to an installation without the store app, with Chatwoot\'s own invitation' do
      account = create(:account)
      admin = member(account, 'admin@example.test', role: :administrator)

      with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil do
        expect(add_agent(account, 'new@example.test', by: admin)).to have_http_status(:ok)
      end

      expect(response.parsed_body).to include('email' => 'new@example.test', 'confirmed' => false)
      expect(account.users.pluck(:email)).to include('new@example.test')
      expect(Inclamo::Invitation.count).to eq(0)
    end

    it 'is the person the store app names, whose e-mail Shopify verified' do
      sam = member(create(:account), 'sam@example.test')

      provision('second-store.myshopify.com', admin: { email: sam.email, name: 'Sam' })

      expect(response).to have_http_status(:created)
      expect(member?(provisioned('second-store.myshopify.com').account, sam)).to be(true)
    end
  end

  describe 'what refuses it' do
    it 'is a person who is in the account already, as before' do
      sam = member(own, 'sam@example.test')

      expect(add_agent(own, sam.email)).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq('Email has already been taken')
      expect(enqueued_jobs.pluck(:job)).not_to include(Inclamo::Invitation::LetterJob)
      expect(waiting(own)).to be_empty
    end

    it 'is an address that is none' do
      expect(add_agent(own, 'nobody at example')).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq('Email is invalid')
      expect(waiting(own)).to be_empty
    end

    it 'is a full account, with the words of its limit' do
      merchant
      Inclamo::UserLimit.write!(own, 1)

      expect(add_agent(own, merchant.email)).to have_http_status(:payment_required)
      expect(waiting(own)).to be_empty
    end

    it 'is an account that is full with the people who were asked and have not answered' do
      add_agents(own, %w[one@example.test two@example.test three@example.test four@example.test])

      expect(add_agent(own, 'five@example.test')).to have_http_status(:payment_required)
      expect(response.parsed_body['error']).to end_with('count too. You can withdraw an invitation.')
      expect(add_agents(own, ['five@example.test'])).to have_http_status(:payment_required)
      # Whom it asked already it can ask again.
      expect(add_agent(own, 'four@example.test')).to have_http_status(:accepted)
      expect(waiting(own).pluck('email')).to contain_exactly('one@example.test', 'two@example.test', 'three@example.test', 'four@example.test')
    end

    it 'is several at once who do not all fit, and none of them is asked' do
      add_agents(own, %w[one@example.test two@example.test])

      expect(add_agents(own, %w[three@example.test four@example.test five@example.test])).to have_http_status(:payment_required)
      send_invitations

      expect(waiting(own).size).to eq(2)
      expect(ActionMailer::Base.deliveries.size).to eq(2)
    end

    it 'is an account that has sent its letters of the day, one by one and among several' do
      merchant
      with_modified_env INCLAMO_WEBSITE_ACCOUNT_DAILY_LETTERS: '1' do
        add_agent(own, 'new@example.test')

        expect(add_agent(own, merchant.email)).to have_http_status(:too_many_requests)
        expect(response.parsed_body).to eq('error' => 'The daily email limit for this account has been reached')
        expect(add_agents(own, [merchant.email])).to have_http_status(:too_many_requests)
      end

      expect(enqueued_jobs.pluck(:job).count(Inclamo::Invitation::LetterJob)).to eq(1)
      expect(waiting(own).pluck('email')).to eq(['new@example.test'])
    end
  end

  it 'takes one letter of the account\'s each time a person is added, and none for one that is sent again' do
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::OpenTimeout) # rubocop:disable RSpec/AnyInstance
    expect { 2.times { add_agent(own, merchant.email) } }.to change(own, :emails_sent_today).by(2)

    expect { 2.times { send_invitations } }.not_to change(own, :emails_sent_today)
    expect(enqueued_jobs.pluck(:job)).to include(Inclamo::Invitation::LetterJob)
  end

  describe 'the name of a person in two accounts' do
    let(:words) { 'This person is also a user of another account, so only they can change their name. You can change their role and status.' }

    before { create(:account_user, account: own, user: merchant, role: :agent) }

    it 'is changed by no administrator, and nothing else of that change is made' do
      expect(change_agent(own, merchant, by: mallory, name: 'Call +1 555 0100', role: 'administrator')).to have_http_status(:unprocessable_entity)

      expect(response.parsed_body).to eq('error' => words)
      expect(merchant.reload.name).to eq('Store Owner')
      expect(own.account_users.find_by(user: merchant)).to be_agent
    end

    it 'stays, while the role and the availability change' do
      expect(change_agent(own, merchant, by: mallory, name: 'Store Owner', role: 'administrator', availability: 'busy')).to have_http_status(:ok)
      expect(own.account_users.find_by(user: merchant)).to have_attributes(role: 'administrator', availability: 'busy')

      expect(change_agent(own, merchant, by: mallory, role: 'agent')).to have_http_status(:ok)
      expect(own.account_users.find_by(user: merchant)).to be_agent
    end

    it 'is changed by the person, also on the page of the agents' do
      expect(change_agent(store, merchant, by: merchant, name: 'Olga Owner')).to have_http_status(:ok)
      expect(merchant.reload.name).to eq('Olga Owner')

      put '/api/v1/profile', params: { profile: { name: 'Olga O.' } }, headers: merchant.create_new_auth_token, as: :json
      expect(merchant.reload.name).to eq('Olga O.')
    end

    it 'is refused in the account\'s language' do
      own.update!(locale: 'uk')

      change_agent(own, merchant, by: mallory, name: 'Another Name')
      expect(response.parsed_body['error']).to eq(I18n.t('inclamo.invitation.name_is_theirs', locale: :uk))
      expect(response.parsed_body['error']).to match(/\p{Cyrillic}/)
    end
  end

  it 'lets an administrator rename a person who has no other account' do
    sam = member(own, 'sam@example.test')

    expect(change_agent(own, sam, by: mallory, name: 'Sam Smith')).to have_http_status(:ok)
    expect(sam.reload.name).to eq('Sam Smith')
  end
end
