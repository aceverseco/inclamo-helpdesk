# frozen_string_literal: true

require 'rails_helper'

# One attempt to come in with Google: for one browser, usable once, for
# fifteen minutes.
RSpec.describe Inclamo::GoogleSignIn::Attempt do
  let(:issued) { described_class.issue(purpose: described_class::SIGN_IN) }

  def keys
    [].tap { |found| Redis::Alfred.scan_each(match: 'INCLAMO_GOOGLE_ATTEMPT::*') { |key| found << key } }
  end

  after { keys.each { |key| Redis::Alfred.delete(key) } }

  it 'gives back what it was started for and with, to the browser that started it' do
    attempt = described_class.issue(purpose: described_class::SIGN_IN, carried: { page: 'the page that started it' })

    taken = described_class.take(attempt.state, attempt.browser_token)

    expect(taken).to be_valid
    expect(taken).to have_attributes(purpose: 'sign_in', carried: { 'page' => 'the page that started it' })
    expect(taken.nonce?(attempt.nonce)).to be(true)
    [nil, '', issued.nonce, attempt.state].each { |other| expect(taken.nonce?(other)).to be(false) }
  end

  it 'is not usable in another browser, and is used up by it' do
    another = described_class.issue(purpose: described_class::SIGN_IN)

    expect(described_class.take(issued.state, another.browser_token)).to have_attributes(outcome: :other_browser, valid?: false)
    expect(described_class.take(another.state, nil)).to have_attributes(outcome: :other_browser, valid?: false)
    expect(described_class.take(issued.state, issued.browser_token)).to have_attributes(outcome: :attempt_unknown, valid?: false)
  end

  it 'is usable once, also by two answers at the same instant' do
    expect(described_class.take(issued.state, issued.browser_token)).to be_valid
    expect(described_class.take(issued.state, issued.browser_token).outcome).to eq(:attempt_unknown)

    attempt = described_class.issue(purpose: described_class::SIGN_IN)
    # Another answer deleted it between this one's read and its delete.
    allow(Redis::Alfred).to receive(:get).and_wrap_original { |original, key| original.call(key).tap { Redis::Alfred.delete(key) } }
    expect(described_class.take(attempt.state, attempt.browser_token).outcome).to eq(:attempt_unknown)
  end

  it 'is usable for fifteen minutes' do
    in_time = described_class.issue(purpose: described_class::SIGN_IN)
    late = described_class.issue(purpose: described_class::SIGN_IN)

    travel_to(14.minutes.from_now) { expect(described_class.take(in_time.state, in_time.browser_token)).to be_valid }
    travel_to(16.minutes.from_now) { expect(described_class.take(late.state, late.browser_token).outcome).to eq(:attempt_unknown) }
  end

  it 'is none of ours when its state was not made here' do
    forged = [nil, '', 'a-state', SecureRandom.urlsafe_base64(32), "#{issued.state}x", issued.state.swapcase, [issued.state], { 'a' => issued.state }]

    forged.each { |state| expect(described_class.take(state, issued.browser_token).outcome).to eq(:attempt_unknown) }
    expect(described_class.take(issued.state, issued.browser_token)).to be_valid
  end

  it 'leaves neither its state, its nonce nor its cookie where it is kept' do
    issued
    kept = keys.flat_map { |key| [key, Redis::Alfred.get(key)] }.join(' ')

    expect(kept).to include('sign_in')
    [issued.state, issued.nonce, issued.browser_token].each { |secret| expect(kept).not_to include(secret) }
  end

  it 'has a cookie for the address Google sends the browser back to, out of the reach of scripts' do
    plain, secure = %w[http https].map do |scheme|
      described_class.cookie(issued, ActionDispatch::TestRequest.create('rack.url_scheme' => scheme))
    end

    expect(plain).to include(value: issued.browser_token, path: '/inclamo/google/callback', httponly: true, same_site: :lax, secure: false)
    expect(plain[:expires]).to be_within(1.minute).of(15.minutes.from_now)
    expect(secure[:secure]).to be(true)
  end

  it 'can have a cookie of its own, by a name that says nothing of its state' do
    another = described_class.issue(purpose: described_class::SIGN_UP)
    name = described_class.own_cookie(issued.state)

    expect(name).to match(/\Ainclamo_google_attempt_\h{16}\z/)
    expect(described_class.own_cookie(issued.state)).to eq(name)
    expect(described_class.own_cookie(another.state)).not_to eq(name)
    expect(issued.state.downcase).not_to include(name.last(16))
  end
end
