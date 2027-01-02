# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/entry_requests')

# A person moves their user to another e-mail address on a hosted installation
# (Inclamo::ChangedAddress, capability changed-address): who may ask, what the
# letter says, and whose browser finishes it.
RSpec.describe 'A changed address of a user', type: :request do
  include ActiveJob::TestHelper

  include_context 'with app admin entry'

  let(:old_address) { 'sam@example.test' }
  let(:new_address) { 'owner@shop.example' }
  let(:password) { 'OwnPassword1!' }
  let(:account) { create(:account, name: 'Win a prize today') }
  let!(:user) { create(:user, email: old_address, name: 'You won 1000 USD', password: password, account: account, role: :administrator) }
  let!(:session) { user.create_new_auth_token }

  around do |example|
    previous = ActionMailer::Base.delivery_method
    ActionMailer::Base.delivery_method = :test
    ActionMailer::Base.deliveries.clear
    with_modified_env(SMTP_ADDRESS: 'mail.example.test') { example.run }
  ensure
    ActionMailer::Base.delivery_method = previous
  end

  # A test environment has no built assets, whose addresses the page names.
  before { allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" } }

  after { Redis::Alfred.scan_each(match: 'INCLAMO_NEW_ADDRESS_LETTERS::*') { |key| Redis::Alfred.delete(key) } }

  def with_letters(&)
    perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob, &)
  end

  def ask_for(address, headers: session)
    with_letters { put '/api/v1/profile', params: { profile: { email: address } }, headers: headers, as: :json }
    response
  end

  def letters
    ActionMailer::Base.deliveries
  end

  def said_by(letter)
    Nokogiri::HTML(letter.body.decoded.force_encoding('UTF-8')).text.squish
  end

  # The address behind the letter's button, without its host.
  def link
    ask_for(new_address) if letters.empty?
    href = Nokogiri::HTML(letters.last.body.decoded).css('a').pluck('href').find { |address| address.include?('confirmation_token') }
    URI.parse(href).request_uri
  end

  def token
    Rack::Utils.parse_query(URI.parse(link).query).fetch('confirmation_token')
  end

  # What the page behind the link sends, and Devise's own address of the same.
  def confirm
    post '/auth/confirmation', params: { confirmation_token: token }, as: :json
    response
  end

  # This browser keeps the session as the dashboard's script writes it.
  def signed_in_with(headers)
    cookies['cw_d_session_info'] = headers.to_json
  end

  def page
    Nokogiri::HTML(response.body)
  end

  def expect_nothing_changed
    expect(user.reload).to have_attributes(email: old_address, uid: old_address, unconfirmed_email: new_address)
    expect(User.from_email(new_address)).to be_nil
  end

  # The page says what to do, and nobody who has the link finishes anything
  # there: not the page, not a request without it, not a program that opens it.
  def expect_refused_everywhere
    expect_the_words
    head link
    expect(confirm).to have_http_status(:unprocessable_entity)
    expect(response.headers['access-token']).to be_nil
    ['text/html', 'application/json'].each do |type|
      get '/auth/confirmation', params: { confirmation_token: token }, headers: { 'Accept' => type }
    end
    expect_nothing_changed
  end

  def expect_the_words
    get link
    expect(response).to have_http_status(:ok)
    expect(page.at_css('h1, h2').text).to eq('A new email address')
    expect(response.headers.to_h.transform_keys(&:downcase)).to include('cache-control' => 'no-store', 'referrer-policy' => 'no-referrer')
  end

  def sign_in_with(address)
    post '/auth/sign_in', params: { email: address, password: password }, as: :json
    response
  end

  describe 'the letter\'s link' do
    it 'changes nothing in a browser where nobody is signed in, and says what to do' do
      expect_refused_everywhere

      get link
      expect(page.css('main p').map { |line| line.text.squish }).to eq(
        ['Was it you who asked to change your email address? Sign in with the address you have used until now, ' \
         'and open the link from the email again in the same browser.',
         'You did not ask for it? Close this page. Nothing changes.']
      )
      expect(page.at_css('main a')['href']).to eq('/app/login?locale=en')
      expect(response.body).not_to include(old_address, user.name, account.name)
    end

    it 'says it in Ukrainian to a browser that asks for it, and leads to the login page in it' do
      get link, headers: { 'Accept-Language' => 'uk-UA,uk;q=0.9,en;q=0.8' }

      expect(page.at_css('html')['lang']).to eq('uk')
      expect(page.at_css('h1, h2').text).to eq('Нова адреса пошти')
      expect(page.at_css('main a')['href']).to eq('/app/login?locale=uk')
    end

    it 'changes nothing where somebody else is signed in' do
      signed_in_with create(:user, account: account).create_new_auth_token

      expect_refused_everywhere
    end

    it 'changes nothing with a session that is over, or with what is none' do
      over = session.merge('access-token' => 'another')
      ['{', '[]', '7', '{}', { 'uid' => { 'a' => 1 }, 'client' => [], 'access-token' => 1 }.to_json,
       session.except('client').to_json, over.to_json].each do |held|
        cookies['cw_d_session_info'] = held
        expect_refused_everywhere
      end

      signed_in_with session
      travel_to(3.months.from_now) { expect_refused_everywhere }
    end

    it 'finishes the change where the person is signed in, who stays signed in and keeps the password' do
      ask_for(new_address)
      signed_in_with session
      # The dashboard's own page opens then, and sends this.
      expect(confirm).to have_http_status(:ok)

      expect(user.reload).to have_attributes(email: new_address, uid: new_address, unconfirmed_email: nil)
      get '/api/v1/profile', headers: response.headers.slice('access-token', 'client', 'uid', 'expiry', 'token-type')
      expect(response.parsed_body['email']).to eq(new_address)
      expect(sign_in_with(new_address)).to have_http_status(:ok)
    end

    it 'opens the dashboard\'s own page for the person who asked, and for a link nobody waits for' do
      allow_any_instance_of(DashboardController).to receive(:index) { |page| page.head :ok } # rubocop:disable RSpec/AnyInstance
      ask_for(new_address)
      signed_in_with session

      get link
      expect(response.body).to be_empty

      reset!
      get '/app/auth/confirmation', params: { confirmation_token: 'nobody\'s' }
      expect(response.body).to be_empty
      get '/app/auth/confirmation', params: { confirmation_token: { a: 1 } }
      expect(response.body).to be_empty
    end

    it 'changes nothing when somebody has the address by then' do
      ask_for(new_address)
      create(:user, email: new_address)
      signed_in_with session

      expect(confirm).to have_http_status(:unprocessable_entity)
      expect(user.reload.email).to eq(old_address)
    end
  end

  # Whoever has a user with that address becomes the administrator of the
  # store's account, with no password asked and no link to set one.
  it 'gives the account of a store to its owner, who opened the letter somebody else asked for' do
    ask_for(new_address)
    get link
    confirm

    provision(admin: { email: new_address })

    expect(response).to have_http_status(:created)
    expect(response.parsed_body).to have_key('password_setup_url')
    expect(provisioned.account.users.sole).not_to eq(user)
    expect(user.reload.accounts).to contain_exactly(account)
    expect(sign_in_with(new_address)).to have_http_status(:unauthorized)

    signed_in_with session
    confirm
    expect(user.reload.email).to eq(old_address)
  end

  describe 'the letter' do
    it 'goes to the new address and holds no word its asker chose' do
      ask_for(new_address)

      letter = letters.sole
      expect(letter.to).to eq([new_address])
      expect(said_by(letter)).to include("Hi #{new_address},", 'Confirm your new email address')
      expect(letter.to_s + letter.body.decoded).not_to include('1000 USD', 'Win a prize', old_address)
      expect(user.reload.name).to eq('You won 1000 USD')
    end

    it 'greets an invited person by their name as before' do
      with_letters { create(:user, email: 'kim@example.test', name: 'Kim', account: account, inviter: user, skip_confirmation: false) }

      expect(said_by(letters.sole)).to include('Hi Kim,')
    end
  end

  describe 'the first confirmation of an address' do
    let(:invited) { create(:user, email: new_address, password: password, account: account, skip_confirmation: false) }

    it 'takes no session, by the page and by Devise\'s own address' do
      post '/auth/confirmation', params: { confirmation_token: invited.confirmation_token }, as: :json
      expect(response).to have_http_status(:ok)
      expect(invited.reload).to be_confirmed

      other = create(:user, skip_confirmation: false)
      get '/auth/confirmation', params: { confirmation_token: other.confirmation_token }
      expect(other.reload).to be_confirmed
    end

    it 'comes before a change: until then no other address is taken' do
      expect(ask_for('kim@example.test', headers: invited.create_new_auth_token)).to have_http_status(:unprocessable_entity)

      expect(response.parsed_body['message']).to eq('You have to confirm your email address before continuing.')
      expect(invited.reload.unconfirmed_email).to be_nil
      expect(letters.map(&:to)).not_to include(['kim@example.test'])
    end
  end

  describe 'a person who is in no account' do
    # As the console deletes one.
    before { perform_enqueued_jobs(only: ActiveRecord::DestroyAssociationAsyncJob) { DeleteObjectJob.perform_now(account) } }

    let(:words) { 'You are in no account now, so your email address cannot be changed. Create an account or join one first.' }

    it 'is told so and has no letter sent, by either address that takes a new one' do
      expect(ask_for(new_address)).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq(words)

      with_letters { put '/auth', params: { email: new_address }, headers: session, as: :json }
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.body).to include(words)

      expect(letters).to be_empty
      expect(user.reload).to have_attributes(email: old_address, unconfirmed_email: nil)
    end

    it 'can change what is theirs besides, sets a new password by a letter, and changes the address in another account' do
      put '/api/v1/profile', params: { profile: { display_name: 'Sam' } }, headers: session, as: :json
      expect(response).to have_http_status(:ok)
      with_letters { post '/auth/password', params: { email: old_address }, as: :json }
      expect(letters.map(&:to)).to eq([[old_address]])

      create(:account_user, user: user, account: create(:account))
      expect(ask_for(new_address)).to have_http_status(:ok)
      expect(letters.last.to).to eq([new_address])
    end
  end

  describe 'in the operator\'s console' do
    before { sign_in(create(:super_admin), scope: :super_admin) }

    def edit(person, **fields)
      with_letters { patch "/super_admin/users/#{person.id}", params: { user: { name: person.name, email: person.email }.merge(fields) } }
      expect(response).to have_http_status(:found)
      person.reload
    end

    it 'is changed at once for whoever confirmed the one before, also in no account' do
      user.account_users.destroy_all

      edit(user, email: new_address, confirmed_at: user.confirmed_at.iso8601)

      expect(user).to have_attributes(email: new_address, unconfirmed_email: nil)
    end

    it 'is corrected for whoever never confirmed one, whose letter then needs no session' do
      invited = create(:user, email: 'mistyped@shop.example', skip_confirmation: false)

      edit(invited, email: new_address, confirmed_at: '')
      expect(invited).to have_attributes(email: 'mistyped@shop.example', unconfirmed_email: new_address)

      expect(confirm).to have_http_status(:ok)
      expect(invited.reload).to have_attributes(email: new_address, confirmed_at: be_present)
    end
  end

  it 'is Chatwoot\'s where no store app works with the helpdesk' do
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) do
      ask_for(new_address)
      expect(said_by(letters.sole)).to include('Hi You won 1000 USD,')

      expect(confirm).to have_http_status(:ok)
      expect(user.reload.email).to eq(new_address)

      user.account_users.destroy_all
      expect(ask_for('kim@example.test', headers: user.create_new_auth_token)).to have_http_status(:ok)
    end
  end
end
