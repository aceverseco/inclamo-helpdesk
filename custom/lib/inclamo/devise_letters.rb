# frozen_string_literal: true

module Inclamo
  # Two letters of Chatwoot have English words alone: the link for a new password
  # and the link that confirms a new e-mail address. A person whose interface
  # language has views of ours for them (custom/app/views/devise/mailer/
  # <letter>.<language>.html.erb, both recorded in CHATWOOT_FILES) reads them in
  # it; everybody else gets Chatwoot's. The links are Chatwoot's in both.
  #
  # Prepended to Devise::Mailer in custom/config/overlay.rb, below
  # ChangedAddress::Letter, which says whom a letter to a new address names.
  module DeviseLetters
    LANGUAGES = %w[uk].freeze
    VIEWS = Rails.root.join('custom/app/views').to_s

    def reset_password_instructions(record, *)
      inclamo_in_language_of(record) { super }
    end

    # The same letter of Chatwoot welcomes and invites; those stay its own.
    def confirmation_instructions(record, *)
      return super if record.unconfirmed_email.blank?

      inclamo_in_language_of(record) { super }
    end

    private

    def inclamo_in_language_of(record)
      language = inclamo_language_of(record)
      return yield unless LANGUAGES.include?(language)

      I18n.with_locale(language) do
        prepend_view_path VIEWS
        @inclamo_own_words = true
        yield
      end
    end

    # As the dashboard has it: the language of the profile, else that of the
    # account the person works in.
    def inclamo_language_of(record)
      account = Current.account || record.active_account_user&.account
      record.ui_settings&.dig('locale').presence || account&.locale
    end

    # Devise has one subject for every confirmation, and Chatwoot's first one
    # confirms or invites: ours is on our own letter alone.
    def subject_for(key)
      @inclamo_own_words ? I18n.t("inclamo.devise_letters.#{key}") : super
    end

    # The line under Chatwoot's layout is English and hangs on the brand's name.
    def liquid_locals
      return super unless @inclamo_own_words

      super.merge(global_config: { 'BRAND_NAME' => '' })
    end
  end
end
