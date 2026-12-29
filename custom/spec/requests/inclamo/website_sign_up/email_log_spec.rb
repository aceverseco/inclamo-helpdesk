# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/sign_up_by_email_requests')

# The operator finds in the log what became of each request to sign up by
# e-mail, of its letter and of its link, with the numbers of the user and the
# account at the end, and nothing personal or secret in any line.
RSpec.describe 'Website sign-up: the log of the way by e-mail', type: :request do
  include_context 'with sign-up by e-mail'

  let(:prefix) { '[inclamo sign-up] ' }
  let(:email) { 'alex.example@example.test' }
  let(:person) { User.from_email(email) }

  # What must be in no line, as it is, in capitals or in an address: the digest
  # of an e-mail is turned back by whoever tries the addresses they know.
  let(:secrets) do
    ['alex.example', 'the-shop-of-alex.example', SignUpByEmailRequests::NAME, SignUpByEmailRequests::PASSWORD, WebsiteSignUpRequests::CAPTCHA_ANSWER,
     Digest::MD5.hexdigest(email), Digest::SHA256.hexdigest(email)]
  end

  # The outcomes the lines of the block name.
  def outcomes_of(&)
    log = logged(&)
    secrets.push(*dashboard_session.values_at('access-token', 'client')) if response && dashboard_session
    secrets.each { |secret| expect(log.downcase).not_to include(secret.downcase, CGI.escape(secret).downcase) }
    log.lines.filter_map { |line| line.split(prefix).last.chomp.delete_prefix('outcome: ') if line.include?(prefix) }
  end

  def ask(**)
    ask_for_letter(website: 'the-shop-of-alex.example', **)
  end

  # A letter's link, which no line holds from now on.
  def link
    ask
    send_letters
    link_in(letters.last).tap { |link| secrets.push(secret_of(link)) }
  end

  it 'follows a new person from the request to the account' do
    expect(outcomes_of { ask }).to eq(['letter_asked'])
    expect(outcomes_of { send_letters }).to eq(['letter_to_new'])
    link = link_in(letters.last)
    secrets.push(secret_of(link))

    opened = logged { open_link(link) }
    expect(opened).to include('/inclamo/sign-up/confirm')
    expect(opened).not_to include(prefix)
    secrets.each { |secret| expect(opened).not_to include(secret) }
    expect(outcomes_of { choose_password(link, 'the-first-try') }).to eq(['password_refused'])
    done = outcomes_of { choose_password(link) }

    expect(done).to eq(["signed_in, user: #{person.id}, account: #{Inclamo::WebsiteAccount.sole.account_id}, account made"])
    expect(outcomes_of { choose_password(link) }).to eq(['link_used'])
  end

  it 'follows a user without an account of their own from the request to theirs' do
    user = create(:user, email: email, account: create(:account), inviter: create(:user))
    ask
    expect(outcomes_of { send_letters }).to eq(['letter_to_user'])

    expect(outcomes_of { press_the_button(link_in(letters.last)) })
      .to eq(["asked_to_sign_in, user: #{user.id}, account: #{Inclamo::WebsiteAccount.sole.account_id}, account made"])
  end

  it 'has one line for each other end of a link' do
    known = link
    member(create(:account), email)
    expect(outcomes_of { choose_password(known) }).to eq(['known'])
    person.destroy!

    waiting = link
    expect(outcomes_of { choose_password(waiting, name: ' ') }).to eq(['name_missing'])
    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::RecordNotFound, email)
    log = nil
    expect(outcomes_of { log = logged { choose_password(waiting) } }).to eq(['not_made'])
    expect(log).to include("[inclamo] website account not made: ActiveRecord::RecordNotFound\n")
    expect(outcomes_of { travel_to(25.hours.from_now) { open_link(waiting) } }).to eq(['link_too_old'])
  end

  it 'has one line for each request the page turned back' do
    expect(outcomes_of { ask_for_letter('alex.example') }).to eq(['email_unreadable'])
    expect(outcomes_of { ask(terms: nil) }).to eq(['terms_missing'])
    expect(outcomes_of { ask(captcha: nil) }).to eq(['captcha_missing'])
    secrets.push('mailinator')
    expect(outcomes_of { ask_for_letter('alex.example@mailinator.com') }).to eq(['throw_away'])
  end

  # The job that looks a new user's picture up is given their email. Queued for
  # a user who was not made after all, it would write it to the log.
  it 'queues nothing about a person whose account was not made' do
    waiting = link
    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_raise(ActiveRecord::RecordNotFound)

    expect { choose_password(waiting) }.not_to have_enqueued_job(Avatar::AvatarFromGravatarJob)

    allow(Inclamo::Provisioning::WebsiteInbox).to receive(:create!).and_call_original
    expect { choose_password(waiting) }.to have_enqueued_job(Avatar::AvatarFromGravatarJob).once
  end
end
