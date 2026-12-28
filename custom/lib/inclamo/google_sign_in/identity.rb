# frozen_string_literal: true

module Inclamo
  module GoogleSignIn
    # Who Google says the person is: the claims of its identity token, taken
    # only when the token was made by Google, for this helpdesk, for this
    # attempt, still holds and calls the email verified. Its signature is not
    # checked again: the token comes from Google itself, over TLS (Exchange).
    # Nothing of it is kept.
    class Identity
      ISSUERS = %w[https://accounts.google.com accounts.google.com].freeze
      GMAIL = '@gmail.com'
      MAX_NAME = 255

      # `name` is nil when Google gives none. Only somebody new gets it
      # (WebsiteSignUp); a user keeps the one they have.
      attr_reader :email, :name

      # Raises Refused with the first thing that is wrong.
      def initialize(token, attempt)
        claims = read(token)
        refuse(:wrong_issuer) unless ISSUERS.include?(claims['iss'])
        refuse(:wrong_audience) unless claims['aud'] == GoogleSignIn.client_id
        refuse(:token_expired) unless claims['exp'].is_a?(Integer) && claims['exp'] > Time.current.to_i
        refuse(:wrong_nonce) unless attempt.nonce?(claims['nonce'])
        refuse(:email_unverified) unless claims['email_verified'] == true

        @email = Provisioning::EntryPayload.email(claims['email']) || refuse(:email_unreadable)
        @name = claims['name'].strip.first(MAX_NAME).presence if claims['name'].is_a?(String)
        @workspace = claims['hd']
      end

      # Whether Google runs the mailbox: it is at gmail.com, or Google names
      # the Workspace it belongs to. An address of any other mail service
      # Google checked once, maybe years ago, and it may be another person's by
      # now, so such an answer proves nothing here.
      def google_mailbox?
        email.end_with?(GMAIL) || (@workspace.is_a?(String) && @workspace.present?)
      end

      private

      def read(token)
        claims, = JWT.decode(token, nil, false)
        claims.is_a?(Hash) ? claims : refuse(:answer_unreadable)
      rescue JWT::DecodeError
        refuse(:answer_unreadable)
      end

      def refuse(outcome)
        raise Refused, outcome
      end
    end
  end
end
