# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# Chatwoot looks a new user's picture up at Gravatar, whose address of it is a
# digest of the e-mail, and writes that address to its log. A digest is turned
# back by whoever tries the addresses they know.
RSpec.describe Inclamo::QuietGravatar, type: :request do
  include_context 'with sign-up by e-mail'

  let(:email) { 'alex@example.test' }
  let(:digest) { Digest::MD5.hexdigest(email) }
  let!(:gravatar) { stub_request(:get, %r{gravatar\.com/avatar/}).to_return(status: 404) }

  # Without it the address would be looked up with a real name server first.
  around { |example| with_modified_env(SAFE_FETCH_ALLOW_PRIVATE_NETWORK: 'true') { example.run } }

  # Both jobs, the one that knows the e-mail and the one that fetches the
  # picture.
  def look_pictures_up
    2.times { perform_enqueued_jobs(only: [Avatar::AvatarFromGravatarJob, Avatar::AvatarFromUrlJob]) }
  end

  # What was logged while the block ran and the pictures were looked up.
  def logged_with_pictures
    logged do
      yield
      look_pictures_up
    end
  end

  def expect_no_digest(log)
    expect(log).to include('Avatar::AvatarFromGravatarJob')
    [digest, Digest::SHA256.hexdigest(email), email].each { |secret| expect(log).not_to include(secret) }
  end

  it 'asks Gravatar nothing about a person who signs up by e-mail or with Google' do
    expect_no_digest(logged_with_pictures { sign_up_by_email })
    reset!
    log = logged_with_pictures { sign_up_with_google(email: 'sam@gmail.com') }

    expect(log).not_to include(Digest::MD5.hexdigest('sam@gmail.com'))
    expect(Inclamo::WebsiteAccount.pluck(:made_via)).to eq(%w[email google])
    expect(gravatar).not_to have_been_requested
  end

  it 'asks nothing about them later either, when they take another e-mail' do
    sign_up_by_email
    look_pictures_up
    person = User.from_email(email)
    person.skip_reconfirmation!
    person.update!(email: 'alex.other@example.test')

    expect(logged { look_pictures_up }).not_to include(Digest::MD5.hexdigest('alex.other@example.test'))
    expect(gravatar).not_to have_been_requested
  end

  describe 'about anybody else' do
    it 'asks as Chatwoot does, and no line holds the digest of their e-mail' do
      expect_no_digest(logged_with_pictures { create(:user, email: email) })

      expect(a_request(:get, %r{gravatar\.com/avatar/#{digest}})).to have_been_made.once
    end

    it 'says in the log that Gravatar failed, and not whom it was asked about' do
      stub_request(:get, %r{gravatar\.com/avatar/}).to_return(status: 500)

      log = logged_with_pictures { create(:user, email: email) }

      expect(log).to include("[inclamo] no picture from Gravatar: SafeFetch::HttpError\n")
      expect_no_digest(log)
    end
  end

  it 'leaves Chatwoot\'s lines about a picture at any other address' do
    stub_request(:get, 'https://pictures.example.test/one.png').to_return(status: 500)
    user = create(:user, email: email)

    log = logged { Avatar::AvatarFromUrlJob.perform_now(user, 'https://pictures.example.test/one.png') }

    expect(log).to include('AvatarFromUrlJob error for https://pictures.example.test/one.png: ')
  end
end
