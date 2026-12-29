# frozen_string_literal: true

# The letter that asks a person to say yes to an account (Inclamo::Invitation).
# It goes the way the letters of website sign-up go: the job is given nothing
# personal, a letter the mail server did not take is sent again for an hour, and
# then, or at once when it is refused for good, the operator is told.
#
# A mailbox gets no more of these in an hour than of those, from all accounts
# together. One over the number waits an hour for its turn, as long as the
# invitation stands.
class Inclamo::Invitation::LetterJob < Inclamo::WebsiteSignUp::LetterJob
  # Not before there is an invitation to read.
  self.enqueue_after_transaction_commit = :always

  def give_up(outcome, error)
    over outcome
    host = URI.parse(Inclamo::Provisioning.helpdesk_url).host
    Inclamo::OperatorAlarm.raise_once('invitation_letter', "Invitations on #{host}: the mail server did not take a letter (#{error}), so a person " \
                                                           'does not learn that an account invites them. If more follow, look at the mail ' \
                                                           "settings: #{sign_up::MAIL_SERVER}, #{sign_up::SENDER} and those beside them.",
                                      every: 1.hour)
  end

  private

  # An account that filled up since still invites: the page says so, and the
  # link works for days.
  def answer(nonce)
    invitation = invitation_of(nonce)
    obstacle = invitation ? invitation.obstacle : :gone
    return obstacle if %i[member gone].include?(obstacle)
    return wait_for_a_place(nonce) unless sign_up::LetterLimit.room?(invitation.email, nonce, place: Inclamo::Invitation::LETTERS)

    Inclamo::Invitation::Mailer.invitation(invitation).deliver_now
    :letter_sent
  end

  def wait_for_a_place(nonce)
    self.class.set(wait: sign_up::LetterLimit::PERIOD).perform_later(nonce)
    :letter_waits
  end

  def over(outcome)
    Inclamo::Invitation.note outcome, invitation_of(arguments.first)
  end

  def invitation_of(nonce)
    Inclamo::Invitation.find_by(nonce: nonce)
  end
end
