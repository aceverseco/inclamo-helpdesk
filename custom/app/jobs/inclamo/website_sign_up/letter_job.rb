# frozen_string_literal: true

require 'net/smtp'

# The letter that answers a request to sign up by e-mail (capability
# website-sign-up, Inclamo::WebsiteSignUp). The page has answered already, and
# the same to everybody: whether the e-mail is known is looked up here only.
#
# A person with an account of their own, or whose mailbox has a website account,
# gets the login page; anybody else gets the link that makes an account. Two
# letters bring it: one to a user who confirmed the e-mail and has none, such as
# an invited colleague, who signs in with the password they have, and one to
# everybody else. A user who never confirmed it is a new person: anybody can
# invite an e-mail that is not theirs, and would keep its owner from signing up.
# No link goes while the day's accounts are made: the page has said so by then,
# unless the last of them was made since.
#
# The job is given the name the registration waits under and nothing of what it
# holds, and it writes nothing personal: of an error only its class and the mail
# server's number, since the server's words name the address. A letter that did
# not go is sent again for an hour; then, or at once when the server refuses it
# for good, the operator is told. The person is told by the page to ask again.
class Inclamo::WebsiteSignUp::LetterJob < ApplicationJob
  # The letter did not go this time. ActiveJob writes the message to the log,
  # and an error report would hold the cause, so neither is the server's.
  class NotSent < StandardError; end

  WAITS = [1.minute, 4.minutes, 10.minutes, 20.minutes, 25.minutes].freeze
  # What a server says of a letter it will never take. The rest may pass: no
  # answer, "later", and a refused sign-in, which the operator can put right.
  REFUSED = [Net::SMTPFatalError, Net::SMTPSyntaxError].freeze

  queue_as :mailers

  retry_on(NotSent, wait: ->(executions) { WAITS.fetch(executions - 1) }, attempts: WAITS.size + 1) do |job, error|
    job.give_up :letter_not_sent, error.message
  end

  def perform(name)
    over answer(name)
  rescue *REFUSED => e
    give_up :letter_refused, words_of(e)
  rescue StandardError => e
    raise NotSent, words_of(e), cause: nil
  end

  def give_up(outcome, error)
    over outcome
    host = URI.parse(Inclamo::Provisioning.helpdesk_url).host
    Inclamo::OperatorAlarm.raise_once('website_sign_up_letter', "Website sign-up on #{host}: the mail server did not take a letter (#{error}), " \
                                                                'so a person waits for a link that does not come. If more follow, look at the mail ' \
                                                                "settings: #{sign_up::MAIL_SERVER}, #{sign_up::SENDER} and those beside them.",
                                      every: 1.hour)
  end

  private

  # What became of it, in the words of the log line.
  def answer(name)
    registration = sign_up::Registration.waiting(name)
    return :letter_too_late unless registration
    return :closed unless sign_up.email_open?
    return :letters_limited unless sign_up::LetterLimit.room?(registration.email, name)

    send_letter(registration)
  end

  def send_letter(registration)
    email = registration.email
    if account?(registration)
      sign_up::Mailer.known_person(email, registration.language).deliver_now
      :letter_to_known
    elsif sign_up::DailyLimit.full?
      sign_up::DailyLimit.alarm
      :too_many_today
    elsif registration.user?
      sign_up::Mailer.person_with_user(email, registration.language, registration.link).deliver_now
      :letter_to_user
    else
      sign_up::Mailer.new_person(email, registration.language, registration.link).deliver_now
      :letter_to_new
    end
  end

  # What is asked of a person who comes back from Google too
  # (Inclamo::WebsiteSignUp::Admission).
  def account?(registration)
    email = registration.email
    (registration.user? && Inclamo::Provisioning::WebsiteAccountForProvedEmail.own_account_of(User.from_email(email)).present?) ||
      Inclamo::WebsiteAccount.of_mailbox(email).present?
  end

  def words_of(error)
    status = error.response&.status if error.is_a?(Net::SMTPError)
    [error.class.name, status].compact.join(' ')
  end

  def over(outcome)
    sign_up::Registration.done_waiting(arguments.first)
    sign_up.note outcome
  end

  def sign_up
    Inclamo::WebsiteSignUp
  end
end
