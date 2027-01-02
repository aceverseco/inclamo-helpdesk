# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# The three letters of signing up by e-mail, in both languages.
RSpec.describe Inclamo::WebsiteSignUp::Mailer do
  include_context 'with sign-up by e-mail'

  let(:email) { 'alex@example.test' }
  let(:secret) { SecureRandom.urlsafe_base64(32) }

  def text_of(letter)
    letter.body.decoded.force_encoding('UTF-8')
  end

  def links_in(letter)
    text_of(letter).scan(%r{\bhttps?://\S+})
  end

  # What the letter says, and its one link below that.
  def expect_letter(letter, subject, text, link)
    expect(letter).to have_attributes(to: [email], from: [SignUpByEmailRequests::SENDER], subject: subject)
    expect(letter[:from].value).to eq("Example Helpdesk <#{SignUpByEmailRequests::SENDER}>")
    expect(letter.mime_type).to eq('text/plain')
    expect(text_of(letter)).to start_with("#{text}\n\n#{link}")
    expect(links_in(letter)).to eq([link])
  end

  it 'gives a new person the link and says what it is for and how long it works' do
    link = "#{ProvisioningRequests::HELPDESK_URL}/inclamo/sign-up/confirm/#{secret}"
    expect(Inclamo::WebsiteSignUp::Registration::LIFETIME).to eq(24.hours)

    expect_letter described_class.new_person(email, 'en', secret), 'Finish creating your Inclamo Helpdesk account',
                  'Open this link, enter your name and choose a password. The link works for 24 hours. ' \
                  'If you did not ask for an account, ignore this email: nothing was created.', link
    expect_letter described_class.new_person(email, 'uk', secret), 'Завершіть створення акаунта Inclamo Helpdesk',
                  'Відкрийте посилання, введіть своє ім’я та придумайте пароль. Посилання діє 24 години. ' \
                  'Якщо ви цього не просили, просто проігноруйте лист: нічого не створено.', link
  end

  it 'gives a user without an account of their own the link, and says that they sign in as before' do
    link = "#{ProvisioningRequests::HELPDESK_URL}/inclamo/sign-up/confirm/#{secret}"

    expect_letter described_class.person_with_user(email, 'en', secret), 'Finish creating your Inclamo Helpdesk account',
                  'You already use Inclamo Helpdesk with this email. To get an account of your own, open this link and press the button. ' \
                  'You will sign in the same way as now. If you did not ask for an account, ignore this email: nothing was created.', link
    expect_letter described_class.person_with_user(email, 'uk', secret), 'Завершіть створення акаунта Inclamo Helpdesk',
                  'Ви вже користуєтеся Inclamo Helpdesk із цією поштою. Щоб отримати власний акаунт, відкрийте посилання й натисніть кнопку. ' \
                  'Входитимете так само, як зараз. Якщо ви цього не просили, просто проігноруйте лист: нічого не створено.', link
  end

  it 'gives a person who has an account the login page and nothing that makes or changes anything' do
    link = "#{ProvisioningRequests::HELPDESK_URL}/app/login?locale="

    expect_letter described_class.known_person(email, 'en'), 'You already have an Inclamo Helpdesk account',
                  'Someone tried to create a new account with this email. You already have one: sign in with the link below. ' \
                  'Forgot your password? You can ask for a link to set a new one on that page.', "#{link}en"
    expect_letter described_class.known_person(email, 'uk'), 'Ви вже маєте акаунт Inclamo Helpdesk',
                  'Хтось намагався створити новий акаунт із цією поштою. У вас він уже є: увійдіть за посиланням нижче. ' \
                  'Забули пароль? На тій сторінці можна попросити посилання, щоб задати новий.', "#{link}uk"
  end

  it 'comes from the sender the operator has set by now' do
    with_modified_env(MAILER_SENDER_EMAIL: 'other@example.test') do
      expect(described_class.known_person(email, 'en').from).to eq(['other@example.test'])
    end
  end

  # Rails logs a delivery that failed with the server's words, and with a
  # talkative log every letter as a whole.
  it 'is not written to the log, sent or refused' do
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io, level: :debug)
    previous = ActionMailer::Base.logger
    ActionMailer::Base.logger = logger

    described_class.new_person(email, 'en', secret).deliver_now
    allow_any_instance_of(Mail::TestMailer).to receive(:deliver!).and_raise(Net::SMTPFatalError, "550 <#{email}> is unknown") # rubocop:disable RSpec/AnyInstance
    expect { described_class.new_person(email, 'en', secret).deliver_now }.to raise_error(Net::SMTPFatalError)

    expect(letters.size).to eq(1)
    [email, secret, 'Open this link'].each { |text| expect(io.string).not_to include(text) }
  ensure
    ActionMailer::Base.logger = previous
  end
end
