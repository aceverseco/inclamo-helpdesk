# frozen_string_literal: true

require Rails.root.join('custom/spec/support/entry_requests')

# Plays an administrator who adds a person to their account and the person who
# answers the letter, in request specs. No letter leaves the process.
module InvitationRequests
  include EntryRequests

  PAGE = '/inclamo/invitation'
  SENT = 'An invitation was sent to this e-mail address. The person appears in the list after they accept it.'

  # An account anybody can have for themselves, as website sign-up makes it.
  def self_made_account(email, website: 'https://example.com', language: 'en')
    maker = Inclamo::Provisioning::WebsiteAccountForProvedEmail
    maker.new(email: email, website_url: website, language: language, made_via: 'operator').call.account
  end

  def add_agent(account, email, by: account.administrators.first, **fields)
    post "/api/v1/accounts/#{account.id}/agents", params: { email: email, name: 'Given Name', role: 'agent' }.merge(fields),
                                                  headers: by.create_new_auth_token, as: :json
    response
  end

  def add_agents(account, emails, by: account.administrators.first)
    post "/api/v1/accounts/#{account.id}/agents/bulk_create", params: { emails: emails }, headers: by.create_new_auth_token, as: :json
    response
  end

  def change_agent(account, user, by: account.administrators.first, **fields)
    patch "/api/v1/accounts/#{account.id}/agents/#{user.id}", params: { agent: fields }, headers: by.create_new_auth_token, as: :json
    response
  end

  def remove_agent(account, user, by: account.administrators.first)
    delete "/api/v1/accounts/#{account.id}/agents/#{user.id}", headers: by.create_new_auth_token, as: :json
    expect(response).to have_http_status(:ok)
  end

  # The jobs that wait at this moment; one that is to be tried again waits on.
  # With a time, those that are due by then.
  def send_invitations(due: nil)
    perform_enqueued_jobs(only: Inclamo::Invitation::LetterJob, at: due)
  end

  def letters(address)
    ActionMailer::Base.deliveries.select { |letter| letter.to == [address] }
  end

  def text_of(letter)
    letter.body.decoded.force_encoding('UTF-8')
  end

  def link_in(letter)
    text_of(letter)[%r{https://\S+}]
  end

  # The link of the newest letter to a person who was just added.
  def invited(account, email, **)
    add_agent(account, email, **)
    expect(response).to have_http_status(:accepted)
    send_invitations
    link_in(letters(email).last)
  end

  def open_invitation(link, headers: {})
    get URI.parse(link).path, headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    response
  end

  # The page's button, as the browser sends its form: a new person's with a name
  # and a password.
  def say_yes(link, headers: {}, **fields)
    post PAGE, params: { invitation: { secret: link.split('/').last }.merge(fields) },
               headers: { 'HTTP_USER_AGENT' => EntryRequests::BROWSER }.merge(headers)
    response
  end

  def page
    Nokogiri::HTML(response.body)
  end

  # What the page says, tags aside.
  def page_text
    page.at_css('main').text.squish
  end

  def said
    page.at_css('#invitation-notice')&.text&.squish
  end

  def member?(account, user)
    AccountUser.exists?(account_id: account.id, user_id: user.id)
  end

  # The invitations that wait for an answer, as the administrator sees them.
  def waiting(account, by: account.administrators.first)
    get "/api/v1/accounts/#{account.id}/inclamo/invitations", headers: by.create_new_auth_token, as: :json
    response.parsed_body['invitations']
  end

  # As if the hour of the letters every mailbox had were over.
  def forget_letters
    keys = []
    Redis::Alfred.scan_each(match: 'INCLAMO_INVITATION_LETTERS::*') { |key| keys << key }
    keys.each { |key| Redis::Alfred.delete(key) }
  end
end

# A hosted helpdesk with a mail server. The page is drawn from built assets,
# which a test environment does not have, so their addresses are made up.
RSpec.shared_context 'with invitations' do
  include_context 'with app admin entry'
  include ActiveJob::TestHelper
  include InvitationRequests

  around do |example|
    # Without a mail server in the environment Chatwoot hands mail to sendmail.
    mailer = Inclamo::WebsiteSignUp::Mailer
    previous = mailer.delivery_method
    mailer.delivery_method = :test
    ActionMailer::Base.deliveries.clear
    with_modified_env(MAILER_SENDER_EMAIL: 'Example Helpdesk <hello@example.test>', SMTP_ADDRESS: 'mail.example.test') { example.run }
  ensure
    mailer.delivery_method = previous
  end

  before do
    allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" }
  end

  after { forget_letters }
end
