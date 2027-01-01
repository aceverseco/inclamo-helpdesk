# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# The page of an invitation for a person who does not prove themselves here yet:
# nobody's address, or a user who never confirmed the e-mail. The yes comes with
# a name and a password and makes, or completes, the user
# (Inclamo::Invitation::Answer).
RSpec.describe 'The page of an invitation, for a new person', type: :request do
  include_context 'with invitations'

  let(:account) { create(:account, name: 'Northwind Garden') }
  let(:admin) { member(account, 'boss@example.test', role: :administrator, name: 'Bea Boss') }
  let(:email) { 'kate@example.test' }
  let(:password) { 'KatesOwn1!' }

  def link(**)
    @link ||= invited(account, email, by: admin, name: 'Kate of the boss', **)
  end

  def kate
    User.from_email(email)
  end

  def join(**fields)
    say_yes(link, name: 'Kate Colleague', password: password, **fields)
  end

  def sign_in_with(password)
    post '/auth/sign_in', params: { email: email, password: password }, as: :json
    response
  end

  def expect_shown_again(words)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(said).to eq(words)
    expect(page.at_css("[name='invitation[secret]']")['value']).to eq(link.split('/').last)
    expect([kate, account.users.count]).to eq([nil, 1])
  end

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  it 'asks for a name and a password, and proposes the name the administrator typed' do
    expect(open_invitation(link)).to have_http_status(:ok)

    expect(page.css('dd').map { |value| value.text.strip }).to eq(['Northwind Garden', 'boss@example.test', 'Agent'])
    expect(page_text).to include('To join, enter your name and choose a password.', 'see your name and e-mail address')
    expect(page.at_css("[name='invitation[email]']").to_h).to include('value' => email, 'readonly' => 'readonly', 'autocomplete' => 'username')
    expect(page.at_css("[name='invitation[name]']").to_h).to include('value' => 'Kate of the boss', 'required' => 'required')
    expect(page.at_css("[name='invitation[password]']").to_h).to include('type' => 'password', 'autocomplete' => 'new-password')
    expect(kate).to be_nil
  end

  # A field in focus takes the browser to it, past the account and the inviter.
  it 'opens at its beginning, and once a field was refused at that field, with the reason beside it' do
    open_invitation(link)
    expect(page.at_css('[autofocus]')).to be_nil

    { 'password' => { password: 'simple' }, 'name' => { name: '' } }.each do |field, refused|
      join(**refused)
      expect(page.css('[autofocus]').pluck('name')).to eq(["invitation[#{field}]"])
      expect(page.at_css('[autofocus]').parent.at_css('#invitation-notice')).to be_present
      expect(page.css('#invitation-notice').size).to eq(1)
    end
  end

  it 'asks a person who signs in here already for neither' do
    member(create(:account), email)

    open_invitation(link)

    expect(page.css('form input').pluck('name')).not_to include('invitation[name]', 'invitation[password]', 'invitation[email]')
  end

  describe 'the yes' do
    it 'makes the user, confirmed, with this one membership, who signs in with that password' do
      link(role: 'administrator', availability: 'busy', auto_offline: false)
      ActionMailer::Base.deliveries.clear
      join
      perform_enqueued_jobs

      expect(response).to have_http_status(:found)
      expect(response.location).to eq("/app/login?error=account-ready&locale=en&sso_account_id=#{account.id}")
      expect(dashboard_session).to be_nil
      expect(kate).to have_attributes(name: 'Kate Colleague', confirmed?: true)
      expect(kate.account_users.sole).to have_attributes(account_id: account.id, role: 'administrator', availability: 'busy', auto_offline: false,
                                                         inviter_id: admin.id)
      expect(ActionMailer::Base.deliveries).to be_empty
      expect(sign_in_with(password)).to have_http_status(:ok)
    end

    it 'is one, however often it is said: the next leads on to the account and changes nothing' do
      join
      before = stored(kate)

      expect { join(name: 'Another Name', password: 'Another1!') }.to not_change(User, :count).and not_change(AccountUser, :count)

      expect(response.location).to eq("/app/login?locale=en&sso_account_id=#{account.id}")
      expect(stored(kate)).to eq(before)
    end

    it 'needs a name' do
      [{ name: nil }, { name: ' ' }].each do |fields|
        join(**fields)
        expect_shown_again('Please enter your name.')
      end
      expect(page.at_css("[name='invitation[name]']")['aria-describedby']).to include('invitation-notice')
    end

    it 'needs a password the helpdesk takes, and says what a refused one lacks' do
      { nil => '6 to 128 characters, a capital letter (A-Z), a small letter (a-z), a digit, a sign such as ! or -',
        'Short1' => 'a sign such as ! or -', 'Пароль1!' => 'a capital letter (A-Z), a small letter (a-z), only Latin letters, digits and signs' }
        .each do |refused, lacking|
          join(password: refused)
          expect_shown_again("This password cannot be used. It has to have: #{lacking}.")
        end
      expect(page.at_css("[name='invitation[name]']")['value']).to eq('Kate Colleague')
      expect(response.body).not_to include('Пароль1!')

      join
      expect(kate).to be_present
    end

    it 'takes no other address than the one it was sent to' do
      join(email: 'other@example.test')

      expect(kate).to be_present
      expect(User.from_email('other@example.test')).to be_nil
    end

    it 'says no before anything is asked when it cannot be accepted' do
      link
      Inclamo::UserLimit.write!(account, 1)

      join(password: 'x')

      expect(said).to start_with('This account has no room for one more person right now.')
      expect(kate).to be_nil
    end
  end

  describe 'a user who never confirmed the e-mail' do
    let(:old_password) { 'Strangers1!' }
    let!(:user) { create(:user, email: email, name: 'Somebody Else', password: old_password, skip_confirmation: false) }
    let(:other) { create(:account) }

    before { create(:account_user, account: other, user: user, inviter: member(other, 'mallory@example.test', role: :administrator)) }

    it 'is asked as a new person is, and nothing of them is told' do
      open_invitation(link)

      expect(page.at_css("[name='invitation[name]']")['value']).to eq('Kate of the boss')
      expect(response.body).not_to include('Somebody Else')
    end

    it 'is made safe by the yes, and stays where they were added before' do
      key = user.access_token.token
      user.enable_two_factor!
      user.update!(otp_required_for_login: true)

      join

      expect(response.location).to eq("/app/login?error=account-ready&locale=en&sso_account_id=#{account.id}")
      expect(user.reload).to have_attributes(name: 'Kate Colleague', confirmed?: true, mfa_enabled?: false)
      expect(user.accounts).to contain_exactly(account, other)
      expect(AccessToken.find_by(token: key)).to be_nil
      expect(sign_in_with(old_password)).to have_http_status(:unauthorized)
      expect(sign_in_with(password)).to have_http_status(:ok)
      expect(Inclamo::ProvisioningEvent.where(outcome: 'user_claimed').pluck(:user_id, :account_id)).to eq([[user.id, account.id]])
    end

    it 'stays as they were when the yes is refused' do
      before = stored(user)

      join(password: 'x')

      expect(stored(user)).to eq(before)
      expect(user.reload.accounts).to contain_exactly(other)
    end
  end

  describe 'a person who comes another way while the invitation waits' do
    it 'is known by the time they answer, and keeps their password' do
      link
      own = self_made_account(email)
      kate.update!(password: 'TheirOwn1!')
      before = stored(kate)

      expect(waiting(account, by: admin).pluck('email')).to eq([email])
      expect(kate.accounts).to contain_exactly(own)
      open_invitation(link)
      expect(page.at_css("[name='invitation[password]']")).to be_nil
      join(password: 'Another1!')

      expect(response.location).to eq("/app/login?locale=en&sso_account_id=#{account.id}")
      expect(stored(kate)).to eq(before)
      expect(kate.accounts).to contain_exactly(own, account)
    end
  end

  describe 'a person whose user is deleted while the invitation waits' do
    let(:agency) { create(:account) }
    let!(:user) { member(agency, email, name: 'Kate of the agency') }

    it 'is asked as a new person when the last account they had removed them' do
      link
      remove_agent(agency, user, by: member(agency, 'agency@example.test', role: :administrator))
      perform_enqueued_jobs(only: Inclamo::RemovedAgentJob)
      expect(kate).to be_nil

      expect(waiting(account, by: admin).pluck('email')).to eq([email])
      open_invitation(link)
      expect(page.at_css("[name='invitation[name]']")['value']).to eq('Kate of the boss')
      join

      expect(kate).to have_attributes(name: 'Kate Colleague', confirmed?: true)
      expect(kate.accounts).to contain_exactly(account)
    end

    it 'has no invitation any more when they deleted it themselves' do
      link
      delete '/auth', headers: user.create_new_auth_token, as: :json
      expect([response.status, kate]).to eq([200, nil])

      expect(waiting(account, by: admin)).to be_empty
      expect(join).to have_http_status(:gone)
      expect(kate).to be_nil
    end
  end

  it 'leaves lines with numbers and nothing personal or secret' do
    link
    log = logged do
      join(name: nil)
      join(password: 'x')
      join
    end

    expect(log.scan(/\[inclamo invitation\] (.*)$/).flatten)
      .to eq(["outcome: name_missing, account: #{account.id}", "outcome: password_refused, account: #{account.id}",
              "outcome: welcome, account: #{account.id}, user: #{kate.id}"])
    # Of the requests themselves: the database's own lines are not written in production.
    requests = log.lines.grep(/Started|Parameters|Completed/).join
    expect(requests).to include('/inclamo/invitation')
    [link.split('/').last, email, 'Kate Colleague', password].each { |words| expect(requests).not_to include(words) }
  end

  describe 'the presses from one network address' do
    around do |example|
      previous = [Rack::Attack.enabled, Rack::Attack.cache.store]
      Rack::Attack.enabled = true
      Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rack::Attack.enabled, Rack::Attack.cache.store = previous
    end

    # The five minutes a limit counts start at fixed times.
    before { travel_to(Time.zone.at(Time.now.to_i / 300 * 300)) }

    def press_from(address = '203.0.113.9', password: 'x')
      join(password: password, headers: { 'REMOTE_ADDR' => address })
    end

    it 'are twenty in five minutes: the next is not looked at, and the link stays' do
      expect(Array.new(20) { press_from.status }.uniq).to eq([422])

      expect(logged { press_from(password: password) }).to include("[inclamo invitation] outcome: too_many_attempts, account: #{account.id}\n")

      expect(response).to have_http_status(:too_many_requests)
      expect(response.headers).to include('Retry-After' => '300', 'Cache-Control' => 'no-store')
      expect(said).to eq('Too many attempts from your network. Please try again in 5 minutes.')
      expect(kate).to be_nil
      press_from('203.0.113.10', password: password)
      expect(kate).to be_present
    end

    it 'are answered without a link that works too' do
      21.times { say_yes('https://helpdesk.example.test/inclamo/invitation/x', headers: { 'REMOTE_ADDR' => '203.0.113.9' }) }

      expect(said).to start_with('This invitation no longer works.')
    end

    it 'have no address for what one over the limit is answered with' do
      get '/inclamo/invitation/too_many_attempts'

      expect(response).to have_http_status(:gone)
    end
  end
end
