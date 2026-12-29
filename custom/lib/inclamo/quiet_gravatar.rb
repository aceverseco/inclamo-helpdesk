# frozen_string_literal: true

module Inclamo
  # Chatwoot asks Gravatar for a picture of each new e-mail. The address of the
  # picture is an unsalted digest of the e-mail, which whoever tries the e-mails
  # they know turns back, so it is personal: Gravatar is asked nothing about
  # those who signed up on the website (WebsiteSignUp), and about the others the
  # address is in no line of the log. Each module is prepended in
  # custom/config/overlay.rb, which silences the jobs' arguments too.
  module QuietGravatar
    ADDRESS = 'https://www.gravatar.com/'

    # Avatar::AvatarFromGravatarJob, which runs once the account is recorded.
    module Lookup
      def perform(avatarable, email)
        super unless WebsiteAccount.signed_up?(avatarable)
      end
    end

    # Avatar::AvatarFromUrlJob, which would name the address it could not fetch.
    # Without a picture, which is the usual answer, there is nothing to say.
    module Fetch
      private

      def fetch_and_attach_avatar(avatarable, avatar_url)
        super
      rescue SafeFetch::Error => e
        raise unless avatar_url.start_with?(ADDRESS)

        Rails.logger.error("[inclamo] no picture from Gravatar: #{e.class}") unless e.message.start_with?('404')
      end
    end
  end
end
