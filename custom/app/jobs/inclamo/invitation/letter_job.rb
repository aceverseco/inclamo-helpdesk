# frozen_string_literal: true

# The letter that asks a person to say yes to an account (Inclamo::Invitation).
# It goes the way the letters of website sign-up go: the job is given nothing
# personal, a letter the mail server did not take is sent again for an hour, and
# then, or at once when it is refused for good, the operator is told.
#
# It runs when it is the letter's turn at the mailbox (LetterTurn), and sends
# nothing when the invitation is over by then.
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

    Inclamo::Invitation::Mailer.invitation(invitation).deliver_now
    :letter_sent
  end

  def over(outcome)
    Inclamo::Invitation.note outcome, invitation_of(arguments.first)
  end

  def invitation_of(nonce)
    Inclamo::Invitation.find_by(nonce: nonce)
  end
end
