# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The operator's command that makes a website account
    # (custom/lib/tasks/inclamo_website_accounts.rake), for accounts of the
    # operator's own and whether or not sign-up is open. It reads what was
    # typed and says what came of it. The operator answers for the email being
    # the person's; nobody accepted the terms, and the record says so.
    class OperatorWebsiteAccount
      # What was typed is not read, or this is no hosted installation: nothing
      # was made.
      class Refused < StandardError; end

      NOT_HOSTED = 'website accounts are for a hosted installation, and this one has no secret of a store app (INCLAMO_APP_PROVISIONING_SECRET)'

      def initialize(email:, website:, language:)
        raise Refused, NOT_HOSTED unless Provisioning.enabled?

        @email = read_email(email)
        @website_url = WebsiteAddress.read(website) || raise(Refused, "#{website.to_s.inspect} does not read as a website, as example.com does")
        @language = Provisioning.language(language) || raise(Refused, "#{language.to_s.inspect} is not a language of Chatwoot, as en and uk are")
      end

      # The lines for the operator's screen, and for nothing else: the link
      # signs in whoever opens it, so it goes to no log. As in the store app's
      # answer, a person who has never signed in gets one again, since the first
      # may be lost.
      def call
        result = WebsiteAccountForProvedEmail.new(email: @email, website_url: @website_url, language: @language, made_via: 'operator').call
        lines = [outcome(result)]
        if result.no_password || PasswordLink.never_signed_in?(result.user)
          lines << "The person sets a password with this link. It works once, for #{User.reset_password_within.inspect}:"
          lines << PasswordLink.make(result.user)
        end
        lines
      end

      private

      def read_email(value)
        email = value.to_s.strip
        return email if email.length <= Payload::MAX_TEXT && Devise.email_regexp.match?(email)

        raise Refused, "#{email.inspect} does not read as an email"
      end

      def outcome(result)
        return "Account #{result.account.id} is made for #{@website_url}." if result.made?

        "Nothing was made: this person has an account of their own already, account #{result.account.id}."
      end
    end
  end
end
