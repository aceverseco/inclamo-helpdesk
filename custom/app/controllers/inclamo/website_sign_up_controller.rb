# frozen_string_literal: true

# The page on which a person makes an account without a Shopify store
# (capability website-sign-up, Inclamo::WebsiteSignUp), and where its form
# leads: on to Google, whose way back is Inclamo::GoogleSignInController's, or
# to a letter, whose link is Inclamo::WebsiteSignUpConfirmationController's. The
# page offers the ways that are open; a closed one has no address, and without
# any there is no page (custom/config/routes.rb).
#
# Drawn by the server, like the sign-in to the administration, with texts in
# custom/config/locales/. What is wrong is said on the page itself, with what
# the person entered kept.
class Inclamo::WebsiteSignUpController < ActionController::Base
  layout false

  # The address limit is asked before anything of the request is believed.
  skip_forgery_protection only: :too_many_attempts
  prepend_before_action { response.headers['Cache-Control'] = 'no-store' }

  # The form is another visit's, or not ours at all.
  rescue_from(ActionController::InvalidAuthenticityToken) { turn_back :form_unknown }

  # What has a text of its own: what the person can put right, and a day that has
  # no more. After anything else that stops an attempt the page says to try again.
  WITH_A_TEXT = %i[website_unreadable terms_missing terms_changed email_unreadable throw_away too_many_today too_many_letters].freeze

  def show
    draw notice: Inclamo::WebsiteSignUp::NOTICES.key(params[:notice])
  end

  # The captcha is asked last: its answer is good for one asking only.
  def google
    problem = form.problem || captcha_problem
    return turn_back(problem) if problem

    attempts = Inclamo::GoogleSignIn::Attempt
    attempt = attempts.issue(purpose: attempts::SIGN_UP, carried: form.carried(language))
    cookies[attempts.own_cookie(attempt.state)] = attempts.cookie(attempt, request)
    # A bare Location: `redirect_to` would write the attempt's state to the log.
    head :found, location: Inclamo::GoogleSignIn.authorize_url(attempt)
  end

  # The answer is the same whoever has the e-mail: nobody has looked yet
  # (Inclamo::WebsiteSignUp::LetterJob). The form stays, to ask again.
  def email
    problem = form.email_problem || captcha_problem || throw_away || nothing_left_today
    return turn_back(problem) if problem

    Inclamo::WebsiteSignUp::LetterJob.perform_later Inclamo::WebsiteSignUp::Registration.ask(form.email_address, form.carried(language))
    Inclamo::WebsiteSignUp.note :letter_asked
    draw notice: :check_mail
  end

  # Not a route: what Inclamo::WebsiteSignUp::Limits answers an attempt over the
  # address limit with.
  def too_many_attempts
    seconds = request.env.fetch(Inclamo::WebsiteSignUp::Limits::WAIT)
    response.headers['Retry-After'] = seconds.to_s
    Inclamo::WebsiteSignUp.note :too_many_attempts
    draw notice: :too_many_attempts, minutes: (seconds / 60.0).ceil, status: :too_many_requests
  end

  private

  def turn_back(problem)
    Inclamo::WebsiteSignUp.note problem
    draw notice: WITH_A_TEXT.include?(problem) ? problem : :try_again, status: :unprocessable_entity
  end

  def captcha_problem
    outcome = Inclamo::WebsiteSignUp::Captcha.outcome(params[Inclamo::WebsiteSignUp::Captcha::FIELD])
    outcome unless outcome == :passed
  end

  def throw_away
    :throw_away if Inclamo::WebsiteSignUp::Admission.throw_away?(form.email_address)
  end

  # The same for everybody, whoever has the e-mail. A link that makes an account
  # is not sent while the day's accounts are made, and there are so many letters
  # in a day. Asked last, since it takes one of them.
  def nothing_left_today
    limits = Inclamo::WebsiteSignUp
    if limits::DailyLimit.full?
      limits::DailyLimit.alarm
      :too_many_today
    elsif !limits::DailyLetters.room?
      limits::DailyLetters.alarm
      :too_many_letters
    end
  end

  def draw(notice: nil, minutes: nil, status: :ok)
    page = { form: form, language: language, notice: notice, minutes: minutes }
    I18n.with_locale(language) { render :show, formats: [:html], status: status, locals: page }
  end

  def form
    fields = params[:sign_up]
    @form ||= Inclamo::WebsiteSignUp::Form.new(fields.is_a?(ActionController::Parameters) ? fields : {})
  end

  def language
    @language ||= Inclamo::WebsiteSignUp::Language.of(params[:lang], request.headers['Accept-Language'])
  end
end
