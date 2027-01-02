# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# How many attempts to sign up one network address may make: five in half an
# hour, and twenty passwords in five minutes. The day's numbers for the whole
# installation are in account_spec.rb and email_spec.rb.
RSpec.describe 'Website sign-up: attempts from one network address', type: :request do
  include_context 'with website sign-up'

  let(:captcha) { a_request(:post, WebsiteSignUpRequests::CAPTCHA_URL) }

  # The half hour a limit counts starts at fixed times: here ten minutes into
  # one.
  before { travel_to(Time.zone.at((Time.now.to_i / 1800 * 1800) + 600)) }

  def continue_from(address = '203.0.113.9', headers: {}, **)
    continue_with_google(headers: { 'REMOTE_ADDR' => address }.merge(headers), **)
  end

  def at_google?
    response.location.to_s.start_with?('https://accounts.google.com/')
  end

  # The page again, with the time to come back and what was entered.
  def expect_refused(line = 'Too many attempts from your network. Please try again in 20 minutes.')
    expect(response).to have_http_status(:too_many_requests)
    expect(response.headers['Retry-After']).to eq('1200')
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(said).to eq(line)
    expect(document.at_css("[name='sign_up[website]']")['value']).to eq('example.com')
    expect(response.location).to be_nil
  end

  it 'refuses the sixth with the time to try again, and takes one from another address' do
    5.times do
      continue_from
      expect(at_google?).to be(true)
    end

    continue_from
    expect_refused
    expect(captcha).to have_been_made.times(5)
    expect(attempt_keys.size).to eq(5)

    continue_from('203.0.113.10')
    expect(at_google?).to be(true)
  end

  it 'says it in the language of the page' do
    6.times { continue_from(lang: 'uk') }

    expect_refused('Забагато спроб із вашої мережі. Спробуйте, будь ласка, ще раз через 20 хвилин.')
    expect(document.at_css('html')['lang']).to eq('uk')
  end

  it 'counts an attempt the page turned back too, and is over after half an hour' do
    5.times { continue_from(website: 'my shop') }
    continue_from
    expect_refused

    travel_to(30.minutes.from_now) { continue_from }

    expect(at_google?).to be(true)
  end

  it 'counts the visitor and not the web server in front, and takes no address a visitor names for themselves' do
    in_front = '10.0.0.2'
    5.times { |number| continue_from(in_front, headers: { 'HTTP_X_FORWARDED_FOR' => "192.0.2.#{number}, 198.51.100.7" }) }
    expect(at_google?).to be(true)

    continue_from(in_front, headers: { 'HTTP_X_FORWARDED_FOR' => '192.0.2.200, 198.51.100.7' })
    expect_refused
    continue_from(in_front, headers: { 'HTTP_X_FORWARDED_FOR' => '198.51.100.8' })
    expect(at_google?).to be(true)
  end

  it 'counts the /64 network of an IPv6 address, which one visitor has to themselves, and an IPv4 address whole' do
    5.times { |number| continue_from("2001:db8:1:1::#{number + 1}") }
    expect(at_google?).to be(true)
    continue_from('2001:db8:1:1:ffff:ffff:ffff:ffff')
    expect_refused
    continue_from('2001:db8:1:2::1')
    expect(at_google?).to be(true)

    # An IPv4 visitor as a server that listens on IPv6 sees them.
    5.times { continue_from('::ffff:203.0.113.9') }
    continue_from
    expect_refused
    continue_from('::ffff:203.0.113.10')
    expect(at_google?).to be(true)
  end

  it 'holds neither the page, nor signing in, nor the way back from Google' do
    continue_from
    attempt = asked
    5.times { continue_from }
    expect_refused

    get WebsiteSignUpRequests::PAGE, headers: { 'REMOTE_ADDR' => '203.0.113.9' }
    expect(response).to have_http_status(:ok)
    get GoogleSignInRequests::START, headers: { 'REMOTE_ADDR' => '203.0.113.9' }
    expect(at_google?).to be(true)
    @asked = attempt
    stub_google(token: identity_token)
    get GoogleSignInRequests::CALLBACK, params: { state: attempt['state'], code: GoogleSignInRequests::CODE },
                                        headers: { 'REMOTE_ADDR' => '203.0.113.9' }
    expect(dashboard_session).to be_present
  end

  it 'is the operator\'s to change, and five again for a number that does not read' do
    with_modified_env(INCLAMO_SIGNUP_ADDRESS_LIMIT: '2') do
      2.times { continue_from }
      expect(at_google?).to be(true)
      continue_from
      expect_refused
    end

    ['', '0', '-1', 'many'].each do |number|
      with_modified_env(INCLAMO_SIGNUP_ADDRESS_LIMIT: number) { continue_from }
      expect(at_google?).to be(true)
      Rack::Attack.cache.store.clear
    end
  end

  describe 'with sign-up by e-mail open too' do
    include_context 'with sign-up by e-mail'

    let(:email) { 'alex@example.test' }

    def ask_from(address = '203.0.113.9', **)
      ask_for_letter(headers: { 'REMOTE_ADDR' => address }, **)
    end

    it 'counts both ways together, and sends no letter over the limit' do
      3.times { continue_from }
      2.times { ask_from }
      expect(said).to start_with('Check your inbox')
      send_letters
      expect(letters.size).to eq(2)

      ask_from
      expect_refused
      expect(document.at_css("[name='sign_up[email]']")['value']).to eq(email)
      expect(send_letters).to eq(0)
      continue_from
      expect_refused

      ask_from('203.0.113.10')
      expect(said).to start_with('Check your inbox')
    end

    it 'sends one mailbox three letters for ten requests from ten addresses, each answered the same' do
      answers = Array.new(10) do |number|
        ask_from("203.0.113.#{number + 20}")
        [response.status, said]
      end
      send_letters

      expect(answers.uniq).to eq([[200, SignUpByEmailRequests::CHECK_MAIL]])
      expect(letters.size).to eq(3)
    end

    it 'holds neither a letter\'s link nor its password' do
      link = link_for
      5.times { ask_from }
      ask_from
      expect_refused

      get URI.parse(link).path, headers: { 'REMOTE_ADDR' => '203.0.113.9' }
      expect(response).to have_http_status(:ok)
      choose_password(link, headers: { 'REMOTE_ADDR' => '203.0.113.9' })
      expect(dashboard_session).to be_present
    end

    describe 'the passwords sent from a letter\'s page' do
      let!(:link) { link_for }

      def send_from(address = '203.0.113.9', password = 'too-weak')
        choose_password(link, password, headers: { 'REMOTE_ADDR' => address })
      end

      def expect_password_refused_unread(line = 'Too many attempts from your network. Please try again in 5 minutes.')
        expect(response).to have_http_status(:too_many_requests)
        expect(response.headers['Retry-After']).to eq('300')
        expect(response.headers['Cache-Control']).to eq('no-store')
        expect(said).to eq(line)
        expect(document.at_css('#sign_up_email')['value']).to eq(email)
        expect(document.at_css("[name='sign_up[secret]']")['value']).to eq(secret_of(link))
      end

      it 'are twenty in five minutes from one address: the next is not looked at, and the link stays' do
        statuses = Array.new(20) { send_from.status }
        expect(statuses.uniq).to eq([422])
        allow(BCrypt::Password).to receive(:create).and_call_original

        expect { send_from('203.0.113.9', SignUpByEmailRequests::PASSWORD) }.not_to(change { made })
        expect_password_refused_unread
        expect(BCrypt::Password).not_to have_received(:create)
        expect(logged { send_from }).to include("[inclamo sign-up] outcome: too_many_attempts\n")

        send_from('203.0.113.10', SignUpByEmailRequests::PASSWORD)
        expect(dashboard_session).to be_present
      end

      it 'are taken again five minutes later' do
        21.times { send_from }
        expect_password_refused_unread

        travel_to(5.minutes.from_now) { send_from('203.0.113.9', SignUpByEmailRequests::PASSWORD) }

        expect(dashboard_session).to be_present
      end

      it 'are counted by the /64 network of an IPv6 address, and apart from the attempts to sign up' do
        20.times { |number| send_from("2001:db8:1:1::#{number + 1}") }
        send_from('2001:db8:1:1:a::1')
        expect_password_refused_unread

        ask_from('2001:db8:1:1::1')
        expect(said).to start_with('Check your inbox')
      end

      it 'are refused in the language of the page, and without a link that works lead back to the sign-up page' do
        theirs = link_for(lang: 'uk')
        20.times { choose_password(theirs, 'x', headers: { 'REMOTE_ADDR' => '203.0.113.9' }) }

        choose_password(theirs, headers: { 'REMOTE_ADDR' => '203.0.113.9' })
        expect(said).to eq('Забагато спроб із вашої мережі. Спробуйте, будь ласка, ще раз через 5 хвилин.')
        choose_password("#{theirs}x", headers: { 'REMOTE_ADDR' => '203.0.113.9' })
        expect_sign_up_page('old-link', lang: nil)
      end

      it 'are not counted while the way by e-mail is closed' do
        with_modified_env(INCLAMO_SIGNUP_EMAIL: nil) { 21.times { send_from } }
        expect(response).to have_http_status(:not_found)

        send_from
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  it 'counts nothing while sign-up is closed' do
    with_modified_env(INCLAMO_SIGNUP_GOOGLE: nil) { 6.times { continue_from } }
    expect(response).to have_http_status(:not_found)

    continue_from

    expect(at_google?).to be(true)
  end
end
