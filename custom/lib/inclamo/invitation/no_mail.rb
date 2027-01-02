# frozen_string_literal: true

# Nobody can be asked: the installation has no mail server or no sender set
# (Inclamo::WebsiteSignUp.mail?), and an invitation is a letter. The
# administrator is told so in place of "invited", in the language of the account
# the request is about: Chatwoot looks for the words once that is left again.
class Inclamo::Invitation::NoMail < CustomExceptions::Base
  attr_reader :message

  def initialize
    super({})
    @message = I18n.t('inclamo.invitation.no_mail')
  end

  # As Chatwoot says that the day's letters are used up; its pages show `error`.
  def to_hash
    { error: message }
  end

  def http_status
    503
  end

  # What nobody would see otherwise: a line for each refusal, and one a day in the
  # operator's chat.
  def self.tell
    Inclamo::Invitation.note :no_mail
    host = URI.parse(Inclamo::Provisioning.helpdesk_url).host
    sign_up = Inclamo::WebsiteSignUp
    Inclamo::OperatorAlarm.raise_once('invitation_no_mail', "Invitations on #{host}: nobody can be invited, because #{sign_up::MAIL_SERVER} or " \
                                                            "#{sign_up::SENDER} is not set. Without the first no other mail leaves either.")
  end
end
