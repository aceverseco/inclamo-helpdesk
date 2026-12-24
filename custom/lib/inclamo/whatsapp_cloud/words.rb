# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The sentences the helpdesk itself puts into a WhatsApp conversation: in
    # place of what a customer sent and nobody can see, and on a message that
    # did not go out. They are stored, so they are in the account's language,
    # not in that of whoever happens to be looking.
    module Words
      SCOPE = 'inclamo.whatsapp_cloud'

      def self.for(account, key, **values)
        I18n.t(key, scope: SCOPE, locale: locale(account), **values)
      end

      # The account's language when these words are written in it, else English.
      def self.locale(account)
        code = account&.locale.to_s.tr('-', '_')
        [code, code.split('_').first].compact_blank.uniq.map(&:to_sym).find do |one|
          I18n.available_locales.include?(one) && I18n.exists?("#{SCOPE}.incoming", one)
        end || :en
      end
    end
  end
end
