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

      NO_NAME = 'the name of the person is missing: visitors of the website see it in the chat. Give it last, as "en,Olena Kovalenko"'
      NOT_HOSTED = 'website accounts are for a hosted installation, and this one has no secret of a store app (INCLAMO_APP_PROVISIONING_SECRET)'

      def initialize(email:, website:, language:, name:)
        raise Refused, NOT_HOSTED unless Provisioning.enabled?

        @email = read_email(email)
        @website_url = read_website(website)
        @language = Provisioning.language(language) || raise(Refused, "#{language.to_s.inspect} is not a language of Chatwoot, as en and uk are")
        @name = PersonName.read(name) || raise(Refused, NO_NAME)
      end

      # The lines for the operator's screen, and for nothing else: the link
      # signs in whoever opens it, so it goes to no log. As in the store app's
      # answer, a person who has never signed in gets one again, since the first
      # may be lost.
      def call
        result = WebsiteAccountForProvedEmail.new(email: @email, name: @name, website_url: @website_url, language: @language,
                                                  made_via: 'operator').call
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

      # Nil for a person without a website: nothing was typed, or a page on a
      # shared host.
      def read_website(value)
        return if value.blank?

        WebsiteAddress.own(WebsiteAddress.read(value) || raise(Refused, "#{value.inspect} does not read as a website, as example.com does"))
      end

      def outcome(result)
        number = result.account.id
        return "Nothing was made: this person has an account of their own already, account #{number}." unless result.made?

        "Account #{number} is made for #{@website_url ? SiteHost.shown(@website_url) : 'a person without a website'}."
      end
    end
  end
end
