# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/invitation_requests')

# What the link of an invitation opens, and the press of the button there
# (Inclamo::InvitationController, capability account-invitation).
RSpec.describe 'The page of an invitation', type: :request do
  include_context 'with invitations'

  let(:account) { create(:account, name: 'Northwind Garden') }
  let(:admin) { member(account, 'boss@example.test', role: :administrator, name: 'Bea Boss') }
  let(:own) { create(:account) }
  let(:sam) { member(own, 'sam@example.test', name: 'Sam Smith') }

  def link(**)
    @link ||= invited(account, sam.email, by: admin, **)
  end

  # Every column of a user as the database has it.
  def stored(user)
    User.connection.select_one("SELECT * FROM users WHERE id = #{Integer(user.id)}")
  end

  # Every invitation as the database has it.
  def kept
    Inclamo::Invitation.order(:id).map(&:attributes)
  end

  # On the way there: over the login page, unless this browser has a session.
  def expect_in_the_account(over: "/app/login?locale=en&sso_account_id=#{account.id}")
    expect(response).to have_http_status(:found)
    expect(response.location).to eq(over)
    expect(member?(account, sam)).to be(true)
  end

  def expect_over
    expect(response).to have_http_status(:gone)
    expect(said).to start_with('This invitation no longer works.')
    expect(page.at_css('form')).to be_nil
    expect(page.at_css('main a')['href']).to eq('/app/login?locale=en')
    expect(member?(account, sam)).to be(false)
  end

  describe 'opening the link' do
    it 'names the account, who invites and the role, and says what follows from a yes' do
      expect(open_invitation(link(role: 'administrator'))).to have_http_status(:ok)

      expect(page.css('dt').map(&:text)).to eq(['Account', 'Invited by', 'Your role'])
      expect(page.css('dd').map { |value| value.text.strip }).to eq(['Northwind Garden', 'boss@example.test', 'Administrator'])
      expect(page_text).to include('see your name and e-mail address', 'sign in with a second factor', 'Nothing changes.')
      expect(page.css('form button').map { |button| button.text.strip }).to eq(['Accept the invitation'])
      expect(said).to be_nil
      expect(response.headers).to include('cache-control' => 'no-store', 'referrer-policy' => 'no-referrer')
    end

    it 'changes nothing, however often and by whom it is opened' do
      address = URI.parse(link).path
      before = [stored(sam), AccountUser.count, kept]

      3.times { open_invitation(link) }
      head address
      expect(response).to have_http_status(:no_content)

      expect([stored(sam), AccountUser.count, kept]).to eq(before)
      expect(dashboard_session).to be_nil
    end

    it 'shows the account\'s name as plain text, shortened, on a line of its own' do
      account.update!(name: "<b>Press</b> \u202Ehere at evil.example #{'x' * 80}")
      open_invitation(link)

      name = page.at_css('dd bdi')
      expect(name.elements).to be_empty
      expect(name.text).to start_with('<b>Press</b>')
      expect(name.text.length).to eq(60)
    end

    it 'speaks the person\'s language, else the account\'s' do
      account.update!(locale: 'uk')
      open_invitation(link)
      expect(page.at_css('html')['lang']).to eq('uk')
      expect(page.at_css('h1').text).to eq('Запрошення до акаунта')

      sam.update!(ui_settings: { 'locale' => 'en' })
      open_invitation(link)
      expect(page.at_css('html')['lang']).to eq('en')
    end
  end

  describe 'the yes' do
    it 'makes the membership the administrator asked for' do
      say_yes(link(role: 'administrator', availability: 'busy', auto_offline: false))

      expect_in_the_account
      expect(account.account_users.find_by(user: sam)).to have_attributes(role: 'administrator', availability: 'busy', auto_offline: false,
                                                                          inviter_id: admin.id)
      expect(waiting(account, by: admin)).to be_empty
    end

    it 'gives no session, sets no password and leaves the second factor as it was' do
      sam.update!(otp_required_for_login: true, otp_secret: User.generate_otp_secret)
      before = stored(sam)

      say_yes(link)

      expect_in_the_account
      expect(stored(sam)).to eq(before)
      expect(dashboard_session).to be_nil
      expect(response.headers.keys.map(&:downcase)).not_to include('access-token')
    end

    it 'is one, however often it is said' do
      say_yes(link)

      expect { say_yes(link) }.not_to change(AccountUser, :count)
      expect_in_the_account
      open_invitation(link)
      expect_in_the_account
    end

    it 'opens the account where the person is signed in, and leaves the session as it is' do
      cookies['cw_d_session_info'] = sam.create_new_auth_token.to_json

      say_yes(link)
      expect_in_the_account over: "/app/accounts/#{account.id}/dashboard"
      expect(response.headers['set-cookie'].to_s).not_to include('cw_d_session_info')

      open_invitation(link)
      expect_in_the_account over: "/app/accounts/#{account.id}/dashboard"
    end

    it 'leads to the login page, which says that the account is ready, where another user is signed in' do
      cookies['cw_d_session_info'] = admin.create_new_auth_token.to_json

      say_yes(link)

      expect_in_the_account over: "/app/login?error=account-ready&locale=en&sso_account_id=#{account.id}"
      expect(cookies['cw_d_session_info']).to be_blank
    end

    it 'leaves that user\'s session as it is when the link is only opened' do
      say_yes(link)
      cookies['cw_d_session_info'] = admin.create_new_auth_token.to_json

      open_invitation(link)

      expect_in_the_account over: "/app/accounts/#{account.id}/dashboard"
      expect(cookies['cw_d_session_info']).to be_present
    end

    it 'leads to the login page in the letter\'s language, also where a session is over' do
      sam.update!(ui_settings: { 'locale' => 'uk' })
      cookies['cw_d_session_info'] = sam.create_new_auth_token.merge('access-token' => 'over').to_json

      say_yes(link)

      expect_in_the_account over: "/app/login?locale=uk&sso_account_id=#{account.id}"
      expect(cookies['cw_d_session_info']).to be_blank
    end

    it 'lets the account ask of the person what it asks of its members' do
      GlobalConfig.clear_cache
      account.update!(enforce_mfa: true)
      expect { say_yes(link) }.to change { sam.reload.mfa_enforced? }.from(false).to(true)
    end

    it 'comes from the page\'s own form' do
      previous = [ActionController::Base.allow_forgery_protection, ActionController::Base.forgery_protection_origin_check]
      ActionController::Base.allow_forgery_protection = ActionController::Base.forgery_protection_origin_check = true
      expect(say_yes(link)).to have_http_status(:unprocessable_entity)
      expect(said).to eq('That did not work. Please try again.')
      expect(member?(account, sam)).to be(false)

      token = page.at_css("[name='authenticity_token']")['value']
      post InvitationRequests::PAGE, params: { authenticity_token: token, invitation: { secret: link.split('/').last } },
                                     headers: { 'HTTP_ORIGIN' => 'null' }
      expect_in_the_account
    ensure
      ActionController::Base.allow_forgery_protection, ActionController::Base.forgery_protection_origin_check = previous
    end
  end

  describe 'an invitation that is over' do
    it 'is one of seven days ago' do
      link
      travel 7.days - 1.minute
      expect(open_invitation(link)).to have_http_status(:ok)

      travel 2.minutes
      open_invitation(link)
      expect_over
      say_yes(link)
      expect_over
    end

    it 'is one that was accepted by a person who was removed since' do
      say_yes(link)
      remove_agent(account, sam, by: admin)

      open_invitation(link)
      expect_over
      say_yes(link)
      expect_over
    end

    it 'is one that waited while the person came in another way and was removed' do
      link
      create(:account_user, account: account, user: sam)
      remove_agent(account, sam, by: admin)

      say_yes(link)
      expect_over
    end

    it 'is one that a newer took the place of, which works' do
      old = link
      travel 1.hour + 1.second
      newer = invited(account, sam.email, by: admin, role: 'administrator')

      say_yes(old)
      expect_over
      say_yes(newer)
      expect_in_the_account
      expect(account.account_users.find_by(user: sam)).to be_administrator
    end

    it 'is one of an administrator who is none any more' do
      link
      admin.account_users.sole.update!(role: :agent)
      say_yes(link)
      expect_over

      admin.account_users.sole.destroy!
      open_invitation(link)
      expect_over
    end

    it 'is one of an account that is suspended or gone' do
      link
      account.update!(status: :suspended)
      say_yes(link)
      expect_over

      account.active!
      Account.where(id: account.id).delete_all
      say_yes(link)
      expect_over
    end

    it 'is one to an e-mail the person has no more, for that person' do
      link
      sam.skip_reconfirmation!
      sam.update!(email: 'sam.smith@example.test')

      # It asks whoever has the mailbox now, who is a new person.
      say_yes(link)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(member?(account, sam)).to be(false)
      say_yes(link, name: 'Sam Other', password: 'OwnPassword1!')
      expect(member?(account, sam)).to be(false)
      expect(account.users.pluck(:email)).to contain_exactly(admin.email, 'sam@example.test')
    end

    it 'is one that this installation did not sign' do
      name, signature = link.split('/').last.split('--')
      add_agent(own, 'other@example.test', by: member(own, 'admin@example.test', role: :administrator))
      other = JSON.generate(Inclamo::Invitation.find_by!(account: own).nonce)
      [nil, '', 'x', name, "#{Base64.urlsafe_encode64(other, padding: false)}--#{signature}"].each do |secret|
        open_invitation("https://helpdesk.example.test#{InvitationRequests::PAGE}/#{secret}")
        expect_over
        say_yes("https://helpdesk.example.test#{InvitationRequests::PAGE}/#{secret}")
        expect_over
      end
    end

    it 'says so in the browser\'s language when nobody knows whose it was' do
      open_invitation("https://helpdesk.example.test#{InvitationRequests::PAGE}/x", headers: { 'Accept-Language' => 'uk-UA,uk;q=0.9' })

      expect(said).to start_with('Це запрошення вже не діє.')
      expect(page.at_css('main a')['href']).to eq('/app/login?locale=uk')
    end
  end

  it 'waits while the account is full, and works once it has room' do
    Inclamo::UserLimit.write!(account, 2)
    link
    third = member(account, 'third@example.test')

    expect(open_invitation(link)).to have_http_status(:ok)
    expect(said).to start_with('This account has no room for one more person right now.')
    expect(say_yes(link)).to have_http_status(:unprocessable_entity)
    expect(said).to start_with('This account has no room for one more person right now.')
    expect(member?(account, sam)).to be(false)

    remove_agent(account, third, by: admin)
    say_yes(link)
    expect_in_the_account
  end

  it 'leaves a line for each press, with numbers and nothing personal or secret' do
    log = logged do
      open_invitation(link)
      say_yes(link)
      remove_agent(account, sam, by: admin)
      say_yes(link)
    end

    numbers = "account: #{account.id}, user: #{sam.id}"
    expect(log.scan(/\[inclamo invitation\] (.*)$/).flatten).to eq(["outcome: letter_sent, #{numbers}", "outcome: accepted, #{numbers}",
                                                                    'outcome: gone'])
    after_the_request_to_add = log.split('outcome: letter_sent').last
    [link.split('/').last, sam.email, admin.email, 'Northwind', 'Sam Smith'].each do |words|
      expect(after_the_request_to_add).not_to include(words)
    end
  end

  it 'is no address of an installation without the store app' do
    address = link
    with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil do
      expect(open_invitation(address)).to have_http_status(:not_found)
      expect(say_yes(address)).to have_http_status(:not_found)
    end
    expect(member?(account, sam)).to be(false)
  end
end
