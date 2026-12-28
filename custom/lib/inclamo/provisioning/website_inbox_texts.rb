# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The words a new account's website inbox starts with (WebsiteInbox): the
    # operator's, from custom/config/website_inbox_texts.yml. They are written
    # into the inbox once and are the team's from then on.
    module WebsiteInboxTexts
      TEXTS = YAML.safe_load(Rails.root.join('custom/config/website_inbox_texts.yml').read).freeze

      module_function

      # The greeting and the starters in the language, or nil when it has no
      # words of its own: another language's are never used instead.
      def in_language(locale, store:)
        texts = TEXTS[locale]
        return unless texts

        { title: texts['title'], tagline: texts['tagline'], starters: starters(texts[store ? 'store' : 'no_store']) }
      end

      # As the widget editor saves them (WebsiteWidget::Settings).
      def starters(entries)
        entries.each.with_index(1).map { |entry, number| entry.slice('label', 'message').merge('id' => "starter-#{number}", 'enabled' => true) }
      end
    end
  end
end
