# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')
require Rails.root.join('custom/spec/support/website_account_notices')

# Where the parts of an account without a store meet (capabilities
# website-sign-up, website-account-notice, account-without-store and
# account-invitation): a person signs up by e-mail, the store app hears of the
# account, its setup gives the chat's code, a visitor writes and the person
# answers; and a person who joined somebody else's account gets one of their own.
# And what is left of all that when the account goes again. Each part alone has
# specs of its own.
RSpec.describe 'An account made on the sign-up page', type: :request do
  include_context 'with sign-up by e-mail'
  include_context 'with the app told of website accounts'

  let(:email) { 'alex@example.test' }

  before { stub_app }

  def person
    User.from_email(email)
  end

  def own_account
    Inclamo::WebsiteAccount.sole.account
  end

  # What a page of the dashboard reads and sends in the session, answered. Rails
  # writes into the headers of a GET with JSON, so each request has its own.
  def ask_in(session)
    lambda do |verb, path, **params|
      public_send(verb, "/api/v1/accounts/#{own_account.id}#{path}", params: params, headers: session.dup, as: :json)
      expect(response).to have_http_status(:ok)
      response.parsed_body
    end
  end

  # The chat on the person's website, by the token its code carries.
  def as_visitor(token)
    post '/api/v1/widget/config', params: { website_token: token }, as: :json
    headers = { 'X-Auth-Token' => response.parsed_body.fetch('website_channel_config').fetch('auth_token') }
    lambda do |verb, path, **params|
      public_send(verb, "/api/v1/widget/#{path}?website_token=#{token}", params: params, headers: headers.dup, as: :json)
      expect(response).to have_http_status(:ok)
      response.parsed_body
    end
  end

  def signed_up
    sign_up_by_email(website: 'Example.com/shop')
    expect(dashboard_session).to be_present
    own_account
  end

  it 'is told to the store app, gives the chat\'s code, and has its first conversation answered' do
    account = signed_up
    expect(response.location).to eq("/app/accounts/#{account.id}/settings/setup")
    # Where the pages of the site will be, for nobody to see yet.
    expect(account.portals.sole).to be_archived
    wish = Inclamo::SiteMove.find_by!(account_id: account.id)
    expect(wish).to be_waiting
    person = ask_in(dashboard_session)

    run
    expect(said.map { |id, body, _| [id, body] })
      .to eq([[account.id, { 'contract' => 2, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL, 'state' => 'active',
                             'created_at' => account.created_at.utc.iso8601, 'site_url' => 'https://example.com', 'language' => 'en',
                             'move_site' => wish.asked_at.utc.iso8601, 'articles' => [] }]])

    setup = person.call(:get, '/inclamo/setup')
    expect(setup).to include('without_store' => true, 'ready' => true, 'store' => nil)
    website = setup.fetch('website')
    expect(website).to include('address' => 'https://example.com')

    visitor = as_visitor(website.fetch('website_token'))
    visitor.call(:post, 'conversations', message: { content: 'Do you ship to Lviv?', timestamp: Time.current.to_s })

    messages = "/conversations/#{person.call(:get, '/conversations').dig('data', 'payload').sole.fetch('id')}/messages"
    expect(person.call(:get, messages).fetch('payload').pluck('content')).to include('Do you ship to Lviv?')
    person.call(:post, messages, content: 'Yes, every day.')

    expect(visitor.call(:get, 'messages').fetch('payload').pluck('content')).to include('Do you ship to Lviv?', 'Yes, every day.')
    # Nothing changed for the store app by any of that.
    run
    expect(said.length).to eq(1)
  end

  # Capability account-invitation: they are in the other account by their own
  # yes, and nothing of it is theirs.
  it 'is one more place for a person who said yes to somebody else\'s account' do
    sam = create(:user, email: email, password: 'TheirPassword1!')
    other = create(:account, name: 'Not theirs')
    boss = create(:user, account: other, role: :administrator)
    post "/api/v1/accounts/#{other.id}/agents", params: { email: email, name: 'Sam', role: 'agent' }, headers: boss.create_new_auth_token, as: :json
    perform_enqueued_jobs(only: Inclamo::Invitation::LetterJob)
    post '/inclamo/invitation', params: { invitation: { secret: secret_of(link_in(letters.sole)) } }
    expect(sam.account_users.pluck(:account_id)).to eq([other.id])

    press_the_button(link_for)

    expect_sent_to_sign_in made: own_account
    expect(sam.account_users.pluck(:account_id, :role)).to contain_exactly([other.id, 'agent'], [own_account.id, 'administrator'])
    post '/auth/sign_in', params: { email: email, password: 'TheirPassword1!' }, as: :json
    expect(response.parsed_body.dig('data', 'account_id')).to eq(own_account.id)
  end

  describe 'that is deleted' do
    # Everything the account and its person can have rows of in the new tables,
    # and what holds an account back.
    def used
      account = signed_up
      run
      conversation = create(:conversation, account: account, inbox: account.inboxes.sole)
      Inclamo::SetupState.create!(account: account, completed_at: Time.current)
      Inclamo::AiIdentityVerification.create!(account: account, contact_inbox: conversation.contact_inbox, user: person,
                                              customer_id: 'gid://shopify/Customer/1', identity_digest: 'digest')
      account
    end

    # The store app hears "suspended" first and "erased" next, and then there is
    # nothing left to tell.
    def expect_gone(account)
      expect(Account.exists?(account.id)).to be(false)
      expect([Inclamo::WebsiteAccount, Inclamo::SetupState, Inclamo::AiIdentityVerification].map(&:count)).to eq([0, 0, 0])
      3.times { run }
      expect(states_said(account)).to eq(%w[active suspended erased])
      expect(notice_of(account)).to be_nil
      reset!
    end

    def expect_another_after(account)
      another = signed_up
      expect(another.id).not_to eq(account.id)
      expect(response.location).to eq("/app/accounts/#{another.id}/settings/setup")
      expect(another.users.sole.email).to eq(email)
      run
      expect(states_said(another)).to eq(%w[active])
    end

    it 'in the operator\'s console goes whole, the app is told, and the person can sign up again with the user they have' do
      account = used
      console = create(:super_admin)

      sign_in(console, scope: :super_admin)
      delete "/super_admin/accounts/#{account.id}"
      perform_enqueued_jobs(only: DeleteObjectJob)

      expect_gone(account)
      # The user stayed, so the letter's page has the button alone.
      press_the_button(link_for(website: 'Example.com/shop'))
      expect_sent_to_sign_in made: own_account
      expect(own_account.id).not_to eq(account.id)
      expect(own_account.users.sole.email).to eq(email)
      run
      expect(states_said(own_account)).to eq(%w[active])
    end

    it 'in the operator\'s console with its person leaves nobody, and they can sign up again as a new person' do
      account = used
      console = create(:super_admin)

      sign_in(console, scope: :super_admin)
      delete "/super_admin/accounts/#{account.id}"
      perform_enqueued_jobs(only: DeleteObjectJob)
      sign_in(console, scope: :super_admin)
      delete "/super_admin/users/#{person.id}"

      expect(person).to be_nil
      expect_gone(account)
      expect_another_after(account)
    end

    it 'after its person marked it for deletion goes whole with them, the app is told, and they can sign up again' do
      account = used
      user = person
      account.update!(custom_attributes: account.custom_attributes.merge('marked_for_deletion_at' => 1.minute.ago.iso8601))

      perform_enqueued_jobs(only: DeleteObjectJob) { Internal::DeleteAccountsJob.perform_now }

      # Chatwoot keeps the user's row without their address.
      expect(user.reload.email).to eq("#{user.id}#{AccountDeletionService::SOFT_DELETE_EMAIL_DOMAIN}")
      expect_gone(account)
      expect_another_after(account)
    end
  end

  it 'stays when its person is deleted in the operator\'s console, and the app is told nothing new' do
    account = signed_up
    run
    console = create(:super_admin)

    sign_in(console, scope: :super_admin)
    delete "/super_admin/users/#{person.id}"
    run

    expect(person).to be_nil
    expect(Inclamo::WebsiteAccount.sole).to have_attributes(account_id: account.id, user_id: nil, made_via: 'email')
    expect(states_said).to eq(%w[active])
  end
end
