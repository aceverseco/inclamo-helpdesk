# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # What the helpdesk itself writes into a dialog of a marketplace, in the
      # account's language: a line in place of what it cannot show, and the name
      # of whoever writes to the shop while the platform tells none.
      class Words
        SCOPE = 'inclamo.marketplaces'
        UNKNOWN = "#{SCOPE}.messages.unknown".freeze

        # `adapter` is the platform's class, `site` the dialog's.
        def initialize(account, adapter, site)
          @adapter = adapter
          @site = site
          @locale = locale_of(account)
        end

        # The name of where a message was written or changed: it is shown within a
        # sentence, so as the platform writes it.
        def platform
          @adapter.title(@site)
        end

        # A line the adapter names by its locale key.
        def label(key)
          say(key, default: UNKNOWN.to_sym)
        end

        def unknown
          say(UNKNOWN)
        end

        def notice(text)
          say("#{SCOPE}.messages.notice", text: text)
        end

        def passed_over
          say("#{SCOPE}.messages.passed_over")
        end

        def file_missing(name)
          say("#{SCOPE}.messages.file_missing", name: name)
        end

        # A file of the dialog's past stays on the platform.
        def past_file(name)
          say("#{SCOPE}.messages.past_file", name: name)
        end

        def nameless
          say(name_key)
        end

        # Whether a contact's name is only ours, written in any language.
        def nameless?(name)
          I18n.available_locales.any? { |locale| I18n.exists?(name_key, locale) && said(name_key, locale) == name }
        end

        # The first line of a conversation with the platform's own people: who is on
        # the other side, and that the buyer is not. `subject` is the number of what
        # the dialog is about.
        def opening(subject)
          say(own_key('opening') || "#{SCOPE}.messages.opening.#{@adapter.counterpart}", subject: subject)
        end

        def phone_attribute
          say("#{SCOPE}.contact.phone")
        end

        private

        def say(key, **)
          said(key, @locale, **)
        end

        def said(key, locale, default: nil, **words)
          sentence = I18n.t(key, locale: locale, **{ default: default }.compact)
          I18n.interpolate(sentence, platform: @adapter.title_for(sentence, locale, @site), **words)
        end

        def name_key
          own_key('contact') || "#{SCOPE}.contact.#{@adapter.counterpart}"
        end

        # A platform whose name does not fit the common sentence has its own.
        def own_key(name)
          key = "#{SCOPE}.platforms.#{@adapter.key}.#{name}"
          key if I18n.exists?(key, :en)
        end

        # The account's language where these words are in it, else English.
        def locale_of(account)
          code = account.locale.to_s.tr('-', '_')
          [code, code.split('_').first].compact_blank.map(&:to_sym).find { |one| I18n.locale_available?(one) && I18n.exists?(UNKNOWN, one) } || :en
        end
      end
    end
  end
end
