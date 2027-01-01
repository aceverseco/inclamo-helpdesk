# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# What a person who signs up by e-mail gave, between the page and the password:
# in Redis for a day, and nowhere else.
RSpec.describe Inclamo::WebsiteSignUp::Registration do
  include SignUpByEmailRequests

  let(:email) { 'alex@example.test' }
  let(:given) do
    { website: 'https://example.com', language: 'uk', terms_version: '2026-12', terms_accepted_at: Time.current.iso8601 }
  end

  after { sign_up_keys.each { |key| Redis::Alfred.delete(key) } }

  # Everything Redis holds of sign-ups, names and values.
  def kept
    sign_up_keys.flat_map { |key| [key, Redis::Alfred.get(key)] }.join("\n")
  end

  it 'waits for its letter under a name that says nothing about the person' do
    asked_at = Time.current.iso8601
    name = travel_to(Time.zone.parse(asked_at)) { described_class.ask(email, given) }

    expect(name).to match(/\A\h{8}-/)
    expect(described_class.waiting(name)).to have_attributes(email: email, website: 'https://example.com', language: 'uk', asked_at: asked_at)
    expect(described_class.waiting(SecureRandom.uuid)).to be_nil

    described_class.done_waiting(name)
    expect(described_class.waiting(name)).to be_nil
  end

  it 'keeps nothing of the terms, which the person who opens the letter accepts there' do
    described_class.ask(email, given)

    expect(JSON.parse(Redis::Alfred.get(sign_up_keys.sole)).keys).to match_array(%w[email website language asked_at])
  end

  it 'is found by the secret of its link, of which Redis holds a digest' do
    secret = described_class.waiting(described_class.ask(email, given)).link

    expect(secret).to match(/\A[A-Za-z0-9_-]{43}\z/)
    expect(described_class.of_link(secret)).to have_attributes(email: email, website: 'https://example.com')
    expect(kept).to include(Digest::SHA256.hexdigest(secret))
    expect(kept).not_to include(secret)
  end

  it 'has a link of its own for each letter, and using one up leaves the other' do
    registration = described_class.waiting(described_class.ask(email, given))
    first = registration.link
    second = registration.link
    expect(first).not_to eq(second)

    described_class.use_up(first)

    expect(described_class.of_link(first)).to be_nil
    expect(described_class.of_link(second)).to have_attributes(email: email)
  end

  it 'forgets the person once its link is used, and remembers that it was' do
    name = described_class.ask(email, given)
    secret = described_class.waiting(name).link
    described_class.done_waiting(name)
    expect(described_class.missing(secret.reverse)).to eq(:link_too_old)

    2.times { described_class.use_up(secret) }

    expect(described_class.missing(secret)).to eq(:link_used)
    expect(kept).not_to include(email, 'example.com')
    expect(Redis::Alfred.ttl(described_class.linked(secret))).to be_between(23.hours.to_i, 24.hours.to_i)
  end

  it 'is nobody\'s for a secret that was changed, or is none' do
    secret = described_class.waiting(described_class.ask(email, given)).link

    ["#{secret}x", secret.chop, secret.reverse, '', nil, '*', "#{secret}\n"].each { |other| expect(described_class.of_link(other)).to be_nil }
  end

  it 'is forgotten a day after the person asked, however late its letter went' do
    name = described_class.ask(email, given)
    secret = nil
    travel_to(59.minutes.from_now) do
      secret = described_class.waiting(name).link
      expect(Redis::Alfred.ttl(described_class.linked(secret))).to be_between(22.hours.to_i, 23.hours.to_i + 60)
    end

    travel_to(23.hours.from_now) { expect(described_class.of_link(secret)).to be_present }
    travel_to(24.hours.from_now + 1.second) do
      expect(described_class.of_link(secret)).to be_nil
      expect(described_class.waiting(name)).to be_nil
    end
  end
end
