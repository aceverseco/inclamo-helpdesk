# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # What a person filled in on the sign-up page: their website, as they type
    # it, or the tick that they have none, and the tick under the terms, with the
    # version of the terms they were shown; and an e-mail, when they sign up by
    # it. An empty one is the page's first showing.
    class Form
      attr_reader :website, :email

      def initialize(fields = {})
        @website = text(fields['website'])
        @no_website = fields['no_website'] == '1'
        @email = text(fields['email'])
        @ticked = fields['terms'] == '1'
        @terms_version = text(fields['terms_version'])
      end

      # The first thing that is wrong, in the words of the log line, or nil. A
      # page left open while the terms changed accepts nothing.
      def problem
        return :terms_changed if @terms_version != WebsiteSignUp.terms_version
        return :website_unreadable unless no_website? || website_url

        :terms_missing unless @ticked
      end

      # The same for the way by e-mail.
      def email_problem
        problem || (:email_unreadable unless email_address)
      end

      # The e-mail as the helpdesk keeps it, nil when it does not read as one
      # address. The letter goes to it, so it is read more strictly than a user's:
      # no list, no quotes, nothing a mail server could take for another address.
      def email_address
        address = Provisioning::EntryPayload.email(email)
        address if address && URI::MailTo::EMAIL_REGEXP.match?(address) && ValidEmail2::Address.new(address).valid?
      end

      def no_website?
        @no_website
      end

      # The tick as the page shows it again: not under terms the person has not
      # seen.
      def ticked?
        @ticked && @terms_version == WebsiteSignUp.terms_version
      end

      # What the attempt carries through Google or through the letter, so nothing
      # is left to fill in after it (Admission, Registration). Through the letter
      # the terms do not go: they are accepted anew on its page. No website goes
      # for a person without one, which a page on a shared host is not.
      def carried(language)
        website = Provisioning::WebsiteAddress.own(website_url) unless no_website?
        { website: website, language: language, terms_version: @terms_version, terms_accepted_at: Time.current.iso8601 }
      end

      private

      def website_url
        Provisioning::WebsiteAddress.read(website)
      end

      def text(value)
        value.is_a?(String) ? value : ''
      end
    end
  end
end
