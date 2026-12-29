# frozen_string_literal: true

module Inclamo
  # A service that refuses what the operator set for it: hCaptcha the keys of
  # the sign-up page, Google the client of signing in with Google. Everybody is
  # turned back then with "try again", which helps nobody, so the operator is
  # told once a day (OperatorAlarm). The last refusal is kept with its time for
  # rake inclamo:sign_in:status, until the service takes the settings again.
  #
  # `word` is the service's own code, one the caller knows: nothing else of an
  # answer is kept or said, and no setting's value.
  module RefusedSettings
    KEY = 'INCLAMO_REFUSED_SETTINGS::%<service>s'
    SERVICES = %i[captcha google].freeze

    module_function

    def refused(service, word)
      ::Redis::Alfred.set(key(service), { word: word, at: Time.current.utc.iso8601 }.to_json)
      host = URI.parse(Provisioning.helpdesk_url).host
      OperatorAlarm.raise_once("refused_settings_#{service}", "Helpdesk #{host}: #{what(service, word)} #{advice(service)}")
    end

    def taken(service)
      ::Redis::Alfred.delete(key(service))
    end

    # For the operator's screen: a line for each service whose last answer was a
    # refusal.
    def lines
      SERVICES.filter_map do |service|
        kept = ::Redis::Alfred.get(key(service))
        next unless kept

        word, at = JSON.parse(kept).values_at('word', 'at')
        "Refused at #{at}, and not accepted since: #{what(service, word)} #{advice(service)}"
      end
    end

    def key(service)
      format(KEY, service: service)
    end

    def what(service, word)
      { captcha: "hCaptcha does not take the captcha's keys (#{word}), so nobody can sign up.",
        google: "Google does not take the client (#{word}), so nobody comes in with Google." }.fetch(service)
    end

    def advice(service)
      { captcha: "Compare #{WebsiteSignUp::CAPTCHA_SITE_KEY} and #{WebsiteSignUp::CAPTCHA_SECRET} with the site key and the secret in hCaptcha.",
        google: "Compare #{GoogleSignIn::CLIENT.join(' and ')} with the client in Google, " \
                "which has to name #{GoogleSignIn.redirect_uri} among its redirect addresses." }.fetch(service)
    end
    private_class_method :key, :what, :advice
  end
end
