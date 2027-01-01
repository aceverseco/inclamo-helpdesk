# frozen_string_literal: true

# The three letters of signing up by e-mail (Inclamo::WebsiteSignUp::LetterJob):
# to a new person, and to a user without an account of their own, the link that
# makes their account, and to one who has an account the login page, with nothing
# in it that makes or changes anything. Which of them goes is seen by the
# mailbox's owner only.
#
# Not one of Chatwoot's mailers: theirs log who they write to and take one kind
# of refusal for a success.
class Inclamo::WebsiteSignUp::Mailer < ActionMailer::Base
  self.raise_delivery_errors = true
  default from: -> { Inclamo::WebsiteSignUp.sender }

  TEXTS = 'inclamo.website_sign_up.letters'

  def new_person(email, language, secret)
    letter(:new_person, email, language, link(secret))
  end

  def person_with_user(email, language, secret)
    letter(:person_with_user, email, language, link(secret))
  end

  def known_person(email, language)
    letter(:known_person, email, language, Inclamo::WebsiteSignUp.login_page(language: language))
  end

  private

  def link(secret)
    "#{Inclamo::WebsiteSignUp::CONFIRM_PATH}/#{secret}"
  end

  # `words` are what the text leaves room for.
  def letter(kind, email, language, path, **words)
    subject = I18n.t("#{self.class::TEXTS}.#{kind}.subject", locale: language)
    text = I18n.t("#{self.class::TEXTS}.#{kind}.text", locale: language, **words)
    mail(to: email, subject: subject) do |format|
      format.text { render plain: "#{text}\n\n#{Inclamo::Provisioning.helpdesk_url}#{path}\n" }
    end
    # Sent by the mail library itself. Rails would write each letter to the log
    # on its way: a refusal with the mail server's words, which name the
    # address, and on a talkative log the whole letter.
    message.delivery_handler = nil
  end
end
