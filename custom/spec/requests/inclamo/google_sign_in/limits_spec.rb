# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/google_sign_in_requests')

# How many attempts one network address may start: thirty in five minutes.
RSpec.describe 'Sign-in with Google: limits', type: :request do
  include_context 'with sign-in with Google'

  let(:limits) { Inclamo::GoogleSignIn::Limits }

  # The five minutes a limit counts start at fixed times: here at the beginning
  # of one.
  before { travel_to(Time.zone.at((Time.now.to_i / 300 * 300) + 1)) }

  def start(from: '203.0.113.9', **headers)
    get GoogleSignInRequests::START, headers: { 'REMOTE_ADDR' => from }.merge(headers.transform_keys(&:to_s))
    response
  end

  def at_google?
    response.location.start_with?('https://accounts.google.com/')
  end

  def expect_refused
    expect_login_page('google-failed')
    expect(response.headers['Cache-Control']).to eq('no-store')
    expect(Array(response.headers['Set-Cookie']).join).not_to include('inclamo_google')
  end

  it 'refuses the thirty-first attempt of an address, and lets one from another address pass' do
    30.times do
      start
      expect(at_google?).to be(true)
    end

    start
    expect_refused
    expect(attempt_keys.size).to eq(30)

    start(from: '203.0.113.10')
    expect(at_google?).to be(true)
  end

  it 'lets the address in again when its five minutes are over' do
    31.times { start }
    expect_refused

    travel_to(5.minutes.from_now) { start }

    expect(at_google?).to be(true)
    expect(Rack::Attack.throttles.fetch(limits::START)).to have_attributes(limit: 30, period: 300)
  end

  it 'counts the visitor and not the web server in front, and takes no address a visitor names for themselves' do
    in_front = '10.0.0.2'
    30.times { |number| start(from: in_front, HTTP_X_FORWARDED_FOR: '198.51.100.7', HTTP_FORWARDED: "for=192.0.2.#{number}") }
    expect(at_google?).to be(true)

    start(from: in_front, HTTP_X_FORWARDED_FOR: '198.51.100.7', HTTP_FORWARDED: 'for=192.0.2.200')
    expect_refused
    start(from: in_front, HTTP_X_FORWARDED_FOR: '192.0.2.201, 198.51.100.7')
    expect_refused

    start(from: in_front, HTTP_X_FORWARDED_FOR: '198.51.100.8')
    expect(at_google?).to be(true)
  end

  it 'counts the /64 network of an IPv6 address, which one visitor has to themselves' do
    30.times { |number| start(from: "2001:db8:1:1::#{(number + 1).to_s(16)}") }
    expect(at_google?).to be(true)

    start(from: '2001:db8:1:1:ffff:ffff:ffff:ffff')
    expect_refused
    start(from: '2001:db8:1:2::1')
    expect(at_google?).to be(true)
  end

  it 'counts nothing but attempts: not a HEAD, not the way back, and nothing while it is closed' do
    40.times do
      head GoogleSignInRequests::START, headers: { 'REMOTE_ADDR' => '203.0.113.9' }
      get GoogleSignInRequests::CALLBACK, params: { state: 'x' }, headers: { 'REMOTE_ADDR' => '203.0.113.9' }
    end
    with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: nil) { 31.times { start } }
    expect(response).to have_http_status(:not_found)

    start

    expect(at_google?).to be(true)
  end

  it 'leaves the answers of the other limits as they are' do
    6.times do |index|
      post '/auth/sign_in', params: { email: 'alex@example.test', password: "wrong-#{index}" }, headers: { 'REMOTE_ADDR' => '203.0.113.9' }, as: :json
    end

    expect(response).to have_http_status(:too_many_requests)
  end
end
