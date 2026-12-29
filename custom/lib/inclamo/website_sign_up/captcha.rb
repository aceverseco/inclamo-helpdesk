# frozen_string_literal: true

require 'net/http'

module Inclamo
  module WebsiteSignUp
    # The check against robots: hCaptcha's widget on the page gives an answer,
    # and this server asks hCaptcha whether it is good, with keys of the
    # operator's own (Chatwoot's are copied into the database at the first read
    # and let everything through when they are missing). Only a clear yes passes.
    #
    # hCaptcha is not told the visitor's network address. The request holds the
    # secret, so it goes past whatever records HTTP calls.
    module Captcha
      # The field hCaptcha's script adds to the form around its widget.
      FIELD = 'h-captcha-response'
      TIME_LIMIT = 5
      # What hCaptcha names when the fault is in our keys and nobody can pass:
      # the operator is told (RefusedSettings).
      WRONG_KEYS = %w[missing-input-secret invalid-input-secret sitekey-secret-mismatch].freeze

      module_function

      # :passed, or why not, in the words of the log line.
      def outcome(answer)
        return :captcha_missing unless answer.is_a?(String) && answer.present?

        response = verify(answer)
        return :captcha_unreachable unless response.is_a?(Net::HTTPOK)

        judge(JSON.parse(response.body.to_s))
      rescue JSON::ParserError
        :captcha_unreadable
      end

      def judge(verdict)
        return :captcha_unreadable unless verdict.is_a?(Hash)

        if verdict['success'] == true
          RefusedSettings.taken(:captcha)
          return :passed
        end
        wrong = Array(verdict['error-codes']) & WRONG_KEYS
        return :captcha_refused if wrong.empty?

        RefusedSettings.refused(:captcha, wrong.first)
        :captcha_keys_wrong
      end

      # One limit for the whole call: Net::HTTP allows its own to each step
      # anew. Nil when there is no answer.
      def verify(answer)
        uri = URI(WebsiteSignUp.captcha_verify_url)
        request = Net::HTTP::Post.new(uri.request_uri, 'Accept' => 'application/json')
        request.set_form_data(secret: WebsiteSignUp.captcha_secret, response: answer, sitekey: WebsiteSignUp.captcha_site_key)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = http.read_timeout = http.write_timeout = TIME_LIMIT
        Timeout.timeout(TIME_LIMIT) { http.start { |connection| Uninstrumented.request(connection, request) } }
      rescue *GoogleSignIn::Exchange::NO_ANSWER
        nil
      end
      private_class_method :judge, :verify
    end
  end
end
