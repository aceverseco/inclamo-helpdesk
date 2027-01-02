# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/entry_requests')

# Capability website-account: an account of a hosted helpdesk that belongs to a
# website, for a person whose email its caller has proved. The person here is
# the one the store app names too (provisioning_requests.rb).
RSpec.describe 'An account that belongs to a website', type: :request do
  include_context 'with app provisioning'
  include EntryRequests

  let(:email) { 'alex@example.test' }
  let(:terms) { { version: '2026-12', accepted_at: Time.utc(2026, 12, 28, 10) } }
  let(:person) { User.from_email(email) }
  let(:strangers_password) { 'Strangers1!' }

  def ask(address = email, **with, &)
    asked = { name: 'Alex Example', website_url: 'https://example.com', language: 'uk', made_via: 'google', terms: terms }.merge(with)
    Inclamo::Provisioning::WebsiteAccountForProvedEmail.new(email: address, **asked).call(&)
  end

  # Rows of everything a website account is made of.
  def kept
    [User, Account, AccountUser, Inbox, Channel::WebWidget, Inclamo::WebsiteWidget, Inclamo::WebsiteAccount, Portal, Inclamo::SiteMove].map(&:count)
  end

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  def memberships(user)
    AccountUser.where(user_id: user.id).pluck(:account_id, :role)
  end

  def sign_in_with(password)
    post '/auth/sign_in', params: { email: email, password: password }, as: :json
    response
  end

  def claims
    Inclamo::ProvisioningEvent.where(outcome: 'user_claimed')
  end

  # An administrator of another account adds the address as an agent, in the
  # dashboard; that account.
  def invited_by_a_stranger
    other = create(:account, name: 'Not theirs')
    stranger = create(:user, account: other, role: :administrator)
    with_modified_env(SMTP_ADDRESS: 'mail.example.test', MAILER_SENDER_EMAIL: 'Helpdesk <hello@example.test>') do
      post "/api/v1/accounts/#{other.id}/agents", params: { email: email, name: 'Somebody Else', role: 'agent' },
                                                  headers: stranger.create_new_auth_token, as: :json
    end
    expect(response).to have_http_status(:success)
    other
  end

  # The same before the helpdesk asked people first: a member at once, whom
  # nobody confirmed.
  def added_by_a_stranger
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { invited_by_a_stranger }.tap { expect(User.from_email(email)).to be_present }
  end

  describe 'a new person' do
    it 'is the administrator of an account named after the website, with its one inbox, its limit and its record' do
      result = ask

      expect(result).to have_attributes(outcome: 'made', user: person, no_password: true)
      expect(person).to have_attributes(name: 'Alex Example', email: email, confirmed_at: be_present)
      account = result.account.reload
      expect(account).to have_attributes(name: 'example.com', locale: 'uk', status: 'active', limits: { 'agents' => 5 })
      expect(memberships(person)).to eq([[account.id, 'administrator']])
      expect(account.inboxes.sole).to have_attributes(name: 'example.com', members: [person])
      expect(account.inboxes.sole.channel).to be_a(Channel::WebWidget).and have_attributes(website_url: 'https://example.com')
      expect(Inclamo::WebsiteAccount.sole).to have_attributes(account_id: account.id, user_id: person.id, made_via: 'google', language: 'uk',
                                                              terms_version: '2026-12', terms_accepted_at: Time.utc(2026, 12, 28, 10))
    end

    it 'without a website is the administrator of an account named after them, on the helpdesk\'s own address and with no site asked for' do
      account = ask(website_url: nil).account.reload

      expect(account).to have_attributes(name: 'Alex Example', locale: 'uk', limits: { 'agents' => 5 })
      expect(account.inboxes.sole).to have_attributes(name: 'Alex Example', members: [person])
      expect(account.inboxes.sole.channel.website_url).to eq(ProvisioningRequests::HELPDESK_URL)
      expect(account.portals.sole).to be_archived.and have_attributes(name: 'Alex Example')
      expect(Inclamo::SiteMove.sole).to have_attributes(account_id: account.id, asked_at: nil, last_asked: [])

      nameless = ask('olena.k@example.test', website_url: nil, name: nil).account
      expect(nameless.name).to eq('olena.k')
    end

    it 'without a website names the account as a user who is there is called' do
      create(:user, email: email, name: 'Alexandra')

      expect(ask(website_url: nil).account.name).to eq('Alexandra')
    end

    it 'has the mailbox of their account written down, whichever way it was made' do
      { 'google' => terms, 'email' => terms, 'operator' => nil }.each do |way, accepted|
        made = ask("#{way}.person@example.test", made_via: way, terms: accepted)

        expect(Inclamo::WebsiteAccount.of_mailbox("#{way}.person+tag@example.test")).to have_attributes(account_id: made.account.id, made_via: way)
      end
    end

    # Capability website-account-agent-connection (spec/models/inclamo/site_move_spec.rb).
    it 'has a closed help center, and the wish to have the site moved into articles there, whichever way it was made' do
      { 'google' => terms, 'email' => terms, 'operator' => nil }.each do |way, accepted|
        made = ask("#{way}.person@example.test", made_via: way, terms: accepted)

        expect(made.account.portals.sole).to have_attributes(archived: true, default_locale: 'uk')
        expect(Inclamo::SiteMove.find_by!(account_id: made.account.id))
          .to be_waiting.and have_attributes(portal: made.account.portals.sole, asked_by: made.user)
      end
    end

    it 'gets the inbox every new account of a hosted helpdesk starts with, as one without a store' do
      allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_call_original

      result = ask

      expect(Inclamo::Provisioning::WebsiteInbox)
        .to have_received(:create!).with(result.account, website_url: 'https://example.com', store: false).once
      expect(Inclamo::WebsiteWidget.find_by!(inbox_id: result.account.inboxes.sole.id).settings).to include('voice' => true)
      expect(Inclamo::TeamQueue.where(account_id: result.account.id)).to exist
    end

    it 'has the account called as people write the website, and the address of its inbox in the form the network knows' do
      account = ask(website_url: 'https://xn--80aairftm.xn--j1amh').account

      expect(account.name).to eq('магазин.укр')
      expect(account.inboxes.sole).to have_attributes(name: 'магазин.укр',
                                                      channel: have_attributes(website_url: 'https://xn--80aairftm.xn--j1amh'))
    end

    # The page of the website reads the names of its team before anybody wrote.
    it 'has no email that visitors of the website see, and a name that is plain text' do
      names = [nil, 'kim@example.test', '<b>Olena</b>'].map.with_index do |name, index|
        result = ask("person-#{index}@example.test", name: name)
        get '/api/v1/widget/inbox_members', params: { website_token: result.account.inboxes.sole.channel.website_token }
        expect(response.media_type).to eq('application/json')
        expect(response.body).not_to include('@')
        response.parsed_body.fetch('payload').sole.fetch('name')
      end

      expect(names).to eq(['person-0', 'kim', '<b>Olena</b>'])
    end

    it 'gets no letter' do
      expect { ask }.to not_have_enqueued_job(ActionMailer::MailDeliveryJob).and not_change { ActionMailer::Base.deliveries.size }
      expect(person.confirmation_sent_at).to be_nil
    end

    it 'has no password anybody knows, and goes by the part of their email before the @ when they gave no name' do
      ask(name: nil)
      expect(person.name).to eq('alex')
      ['', email, 'example.com', 'Password1!'].each { |guess| expect(sign_in_with(guess)).to have_http_status(:unauthorized) }

      ask('sam@example.test', name: '  ', website_url: 'https://sam.example')
      expect(User.from_email('sam@example.test').name).to eq('sam')
      expect(User.from_email('sam@example.test').encrypted_password).not_to eq(person.encrypted_password)
    end

    it 'is known by the email in whatever case it is given' do
      made = ask(' Alex@Example.TEST ')

      expect(person.email).to eq(email)
      expect(ask).to have_attributes(outcome: 'existed', account: made.account)
    end

    it 'lands in the dashboard and not in Chatwoot\'s first-run questions' do
      result = ask
      headers = person.create_new_auth_token

      get '/api/v1/profile', headers: headers
      expect(response.parsed_body['accounts'].sole).to include('id' => result.account.id, 'role' => 'administrator', 'status' => 'active',
                                                               'onboarding_step' => nil)
      get "/api/v1/accounts/#{result.account.id}", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('name' => 'example.com', 'locale' => 'uk')
      expect(response.parsed_body.fetch('custom_attributes', {})).not_to have_key('onboarding_step')
    end

    it 'leaves the current account of the caller as it was' do
      Current.account = create(:account)

      expect { ask }.not_to(change(Current, :account))
    ensure
      Current.reset
    end

    it 'is written down for the operator\'s command without terms, which nobody accepted' do
      ask(made_via: 'operator', terms: nil)

      expect(Inclamo::WebsiteAccount.sole).to have_attributes(made_via: 'operator', terms_version: nil, terms_accepted_at: nil)
    end
  end

  describe 'when a part of it cannot be made' do
    {
      'the user' => [Inclamo::Provisioning::Claim, :unusable_password],
      'the account' => [AccountBuilder, :new],
      'the limit of users' => [Inclamo::UserLimit, :write!],
      'the inbox' => [Inclamo::Provisioning::WebsiteInbox, :create!],
      'the widget of the inbox' => [Inclamo::WebsiteWidget, :create!],
      'the record' => [Inclamo::WebsiteAccount, :create!],
      'the help center' => [Portal, :create!],
      'the wish to move the site' => [Inclamo::SiteMove, :of]
    }.each do |part, (object, method)|
      it "leaves nothing without #{part}, and the next attempt makes all" do
        allow(object).to receive(method).and_raise(ActiveRecord::StatementInvalid, 'gone')
        expect { expect { ask }.to raise_error(ActiveRecord::StatementInvalid, 'gone') }.not_to(change { kept })

        allow(object).to receive(method).and_call_original
        expect { expect(ask).to be_made }.to(change { kept }.to(kept.map { |count| count + 1 }))
      end
    end

    it 'leaves a person who never confirmed the email as they were, and records no claim' do
      user = create(:user, email: email, password: strangers_password, skip_confirmation: false)
      before = stored(user)
      allow(Inclamo::WebsiteAccount).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect { ask }.to raise_error(ActiveRecord::StatementInvalid)

      expect(stored(user)).to eq(before)
      expect(claims).to be_empty
    end

    it 'is not tried a second time for a reason that is no other attempt\'s user' do
      allow(AccountBuilder).to receive(:new).and_call_original

      expect { expect { ask(made_via: 'shopify') }.to raise_error(ActiveRecord::RecordInvalid) }.not_to(change { kept })

      expect(AccountBuilder).to have_received(:new).once
    end
  end

  describe 'a check of the caller' do
    let(:refused) { Class.new(StandardError) }

    it 'runs before the account is made, and leaves nothing when it refuses' do
      expect { expect { ask { raise refused } }.to raise_error(refused) }.not_to(change { kept })

      accounts = Account.count
      expect(ask { expect(Account.count).to eq(accounts) }).to be_made
      expect(Account.count).to eq(accounts + 1)
    end

    it 'is not asked for a person who has an account of their own' do
      own = ask.account

      expect(ask { raise refused }).to have_attributes(outcome: 'existed', account: own)
    end
  end

  describe 'a person who has an account of their own' do
    it 'gets no other from a store\'s account, and their accounts and password stay as they were' do
      provision
      before = stored(person)
      made = nil

      expect { made = ask }.not_to(change { kept })

      expect(made).to have_attributes(outcome: 'existed', account: provisioned.account, user: person, no_password: false)
      expect(stored(person)).to eq(before)
      expect(memberships(person)).to eq([[provisioned.account_id, 'administrator']])
    end

    it 'gets no other from a website account, whatever website they name' do
      own = ask.account

      expect { expect(ask(website_url: 'https://other.example').account).to eq(own) }.not_to(change { kept })
      expect(own.reload.name).to eq('example.com')
    end

    it 'is answered the oldest when there are several' do
      user = create(:user, email: email)
      accounts = create_list(:account, 2)
      accounts.reverse_each { |account| create(:account_user, account: account, user: user, role: :agent) }

      expect(ask.account).to eq(accounts.first)
    end

    it 'has one again after theirs was deleted, at once and with nothing of the first' do
      first = ask.account
      create(:conversation, account: first, inbox: first.inboxes.sole)
      # The job that takes the members out is still waiting.
      DeleteObjectJob.perform_now(first)
      expect(Inclamo::WebsiteAccount.count).to eq(0)

      second = ask

      expect(second).to be_made
      expect(second.account.id).not_to eq(first.id)
      expect(second.account.conversations.count).to eq(0)
      expect(second.account.inboxes.count).to eq(1)
      expect(Inclamo::WebsiteAccount.sole.account_id).to eq(second.account.id)
    end
  end

  describe 'a person without one' do
    it 'gets one when somebody only invited them, and stays in the other account with their role' do
      other = create(:account)
      user = create(:user, email: email, password: 'OwnPassword1!', account: other, role: :agent,
                           inviter: create(:user, account: other, role: :administrator))

      result = ask

      expect(result).to have_attributes(outcome: 'made', user: user, no_password: false)
      expect(memberships(user)).to contain_exactly([other.id, 'agent'], [result.account.id, 'administrator'])
      expect(AccountUser.find_by!(account: other, user: user).inviter).to eq(other.administrators.sole)
      expect(sign_in_with('OwnPassword1!')).to have_http_status(:ok)
      expect(claims).to be_empty
    end

    it 'gets one while an invitation of a stranger\'s waits for them, which waits on' do
      other = invited_by_a_stranger
      expect(User.from_email(email)).to be_nil

      result = ask

      expect(result).to have_attributes(outcome: 'made', no_password: true)
      expect(memberships(person)).to eq([[result.account.id, 'administrator']])
      expect(Inclamo::Invitation.waiting.pluck(:account_id, :email)).to eq([[other.id, email]])
      expect(claims).to be_empty
    end

    it 'is made safe first when a stranger added the address and nobody opened the letter' do
      other = added_by_a_stranger
      user = person
      expect(user).not_to be_confirmed
      user.update!(password: strangers_password)
      session = user.create_new_auth_token
      get '/api/v1/profile', headers: session
      expect(response).to have_http_status(:ok)

      result = ask

      expect(result).to have_attributes(outcome: 'made', user: user, no_password: true)
      expect(user.reload).to have_attributes(name: 'Alex Example', confirmed_at: be_present)
      expect(memberships(user)).to contain_exactly([other.id, 'agent'], [result.account.id, 'administrator'])
      get '/api/v1/profile', headers: session
      expect(response).to have_http_status(:unauthorized)
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
      expect(claims.sole).to have_attributes(user_id: user.id, account_id: result.account.id, shop_domain: nil, request_id: nil)
    end

    it 'does not get the account somebody registered with their address' do
      user = create(:user, email: email, password: strangers_password, skip_confirmation: false)
      registered = create(:account_user, account: create(:account, name: 'Not theirs'), user: user, role: :administrator).account

      result = ask

      expect(result).to be_made
      expect(memberships(user)).to eq([[result.account.id, 'administrator']])
      expect(Account.exists?(registered.id)).to be(true)
    end

    it 'gets one when they are a user of no account' do
      user = create(:user, email: email, name: 'Their Own Name', password: 'OwnPassword1!')

      expect { expect(ask).to have_attributes(outcome: 'made', user: user, no_password: false) }.not_to change(User, :count)
      expect(user.reload.name).to eq('Their Own Name')
      expect(sign_in_with('OwnPassword1!')).to have_http_status(:ok)
    end
  end

  describe 'a password the person chose' do
    let(:chosen) { 'OwnPassword1!' }
    let(:refused) { Inclamo::Provisioning::WebsiteAccountForProvedEmail::ConfirmedBefore }

    it 'is a new person\'s, whom nobody needs to give a link' do
      result = ask(password: chosen)

      expect(result).to have_attributes(outcome: 'made', user: person, no_password: false)
      expect(sign_in_with(chosen)).to have_http_status(:ok)
      expect(response.headers['access-token']).to be_present
    end

    it 'replaces a stranger\'s on a user nobody confirmed' do
      other = added_by_a_stranger
      person.update!(password: strangers_password)

      result = ask(password: chosen)

      expect(result).to have_attributes(outcome: 'made', user: person, no_password: false)
      expect(memberships(person)).to contain_exactly([other.id, 'agent'], [result.account.id, 'administrator'])
      expect(sign_in_with(strangers_password)).to have_http_status(:unauthorized)
      expect(sign_in_with(chosen)).to have_http_status(:ok)
      expect(claims.sole).to have_attributes(user_id: person.id, account_id: result.account.id)
    end

    it 'is never set on a user who confirmed the email, and nothing is made for them' do
      user = create(:user, email: email, password: strangers_password)
      before = stored(user)

      expect { expect { ask(password: chosen) }.to raise_error(refused) }.not_to(change { kept })
      expect(stored(user)).to eq(before)

      ask
      before = stored(user)
      expect { expect { ask(password: chosen) }.to raise_error(refused) }.not_to(change { kept })
      expect(stored(user)).to eq(before)
    end

    it 'is not left on a user when the account cannot be made' do
      user = create(:user, email: email, password: strangers_password, skip_confirmation: false)
      before = stored(user)
      allow(Inclamo::WebsiteAccount).to receive(:create!).and_raise(ActiveRecord::StatementInvalid, 'gone')

      expect { ask(password: chosen) }.to raise_error(ActiveRecord::StatementInvalid)

      expect(stored(user)).to eq(before)
    end
  end

  describe 'the log' do
    it 'tells of each account by numbers, with nothing personal' do
      added_by_a_stranger
      made = nil

      text = logged do
        made = ask
        ask
      end

      expect(text).to include("[inclamo] website account made: account #{made.account.id}, user #{person.id}, by google",
                              "[inclamo] website account existed: account #{made.account.id}, user #{person.id}, by google",
                              "unconfirmed user #{person.id} made safe for account #{made.account.id}, accounts left: none")
      [email, 'Alex Example', 'example.com'].each { |personal| expect(text).not_to include(personal) }
    end
  end
end
