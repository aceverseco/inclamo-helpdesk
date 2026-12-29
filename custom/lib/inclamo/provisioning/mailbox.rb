# frozen_string_literal: true

module Inclamo
  module Provisioning
    # One mailbox under several spellings of its address: what stands after a
    # "+" is a tag of its owner's, at any mail service, and Gmail reads a name
    # with dots as the one without and has two domains for the same mailbox. Only
    # website accounts are compared this way
    # (WebsiteAccount.of_mailbox); a user keeps the address as they wrote it.
    module Mailbox
      GMAIL = 'gmail.com'
      GMAILS_OTHER_NAME = 'googlemail.com'

      module_function

      # What is kept in place of the address: a digest under a key of this
      # installation's, the same for every spelling.
      def digest(email)
        OpenSSL::HMAC.hexdigest('SHA256', key, plain(email))
      end

      def same?(one, other)
        plain(one) == plain(other)
      end

      # The spelling all others are compared by. An address that begins with a
      # "+" has no other name.
      def plain(email)
        name, _at, domain = email.strip.downcase.rpartition('@')
        domain = GMAIL if domain == GMAILS_OTHER_NAME
        name = name.split('+', 2).first unless name.start_with?('+')
        name = name.delete('.') if domain == GMAIL
        "#{name}@#{domain}"
      end

      def key
        @key ||= Rails.application.key_generator.generate_key('inclamo/website-account/mailbox', 32)
      end
      private_class_method :plain, :key
    end
  end
end
