# frozen_string_literal: true

module Inclamo
  # A person moves their user to another e-mail address, on an installation that
  # works with a store app (capability changed-address). There an address opens
  # an account: the store app's signed request makes the user who has confirmed
  # it the administrator of the store's account (Provisioning::NewAccount), and
  # so do Google's word and a sign-up letter for a website's. So a user has a new
  # address only when one person has both: the letter sent there, and the session
  # of that very user. The first confirmation of an address, the letter for a new
  # password, the platform's API and the operator's console are Chatwoot's.
  #
  #   Holder      on User: who may ask for the change, how often, and what
  #               finishes it;
  #   Profile     the page where they ask;
  #   Link        what the page behind the letter's link sends;
  #   Letter      the letter to the new address;
  #   ByOperator  the console's own change.
  #
  # Prepended in custom/config/overlay.rb. Whoever opens the link elsewhere is
  # shown Inclamo::ChangedAddressController in place of the dashboard's page.
  module ChangedAddress
    module_function

    # Whether a person changes the user's address, who confirmed the one before,
    # and it waits for them. An address the operator corrects for somebody who
    # never confirmed one is a first confirmation.
    def waits?(user)
      Provisioning.enabled? && user.confirmed? && user.pending_reconfirmation?
    end

    # The user whose change a letter's link finishes, nil for any other link.
    def of_link(token)
      user = User.find_by(confirmation_token: token) if Provisioning.enabled? && token.is_a?(String) && token.present?
      user if user && waits?(user)
    end

    # A link that this browser cannot finish the change with.
    def elsewhere?(request)
      user = of_link(request.params['confirmation_token'])
      user.present? && user != Provisioning::EntrySession.user_of(request)
    end

    module Holder
      extend ActiveSupport::Concern

      # Places of their own for these letters (WebsiteSignUp::LetterLimit).
      LETTERS = 'INCLAMO_NEW_ADDRESS_LETTERS::%<mailbox>s::%<number>s'

      prepended do
        attr_accessor :inclamo_changed_by_operator

        validate :inclamo_who_changes_the_address, :inclamo_letter_to_the_mailbox, on: :update, if: :inclamo_asks_for_another_address?
      end

      # `by` is the user who is signed in where the link was opened.
      def confirm(args = {})
        return super if !ChangedAddress.waits?(self) || args[:by] == self

        errors.add(:base, I18n.t('inclamo.changed_address.sign_in_first'))
        false
      end

      private

      # A change that waits for no letter is the operator's or the platform's.
      def inclamo_asks_for_another_address?
        !@bypass_confirmation_postpone && !inclamo_changed_by_operator && will_save_change_to_email? && Provisioning.enabled?
      end

      def inclamo_who_changes_the_address
        errors.add(:base, I18n.t('devise.failure.unconfirmed')) unless confirmed?
        errors.add(:base, I18n.t('inclamo.changed_address.no_account')) if accounts.empty?
      end

      # The new address gets few letters in an hour, whoever asks. A change that
      # is looked at twice is one letter.
      def inclamo_letter_to_the_mailbox
        @inclamo_letter ||= SecureRandom.uuid
        return if errors.any? || WebsiteSignUp::LetterLimit.room?(email, @inclamo_letter, place: LETTERS)

        errors.add(:base, I18n.t('inclamo.changed_address.too_many_letters'))
      end
    end

    # A profile is in no account, so Chatwoot would say a refusal in the
    # installation's language. It is said in the person's, or in that of the
    # account they work in.
    module Profile
      def update
        return super unless Provisioning.enabled?

        @current_account = @user.active_account_user&.account
        switch_locale_using_account_locale { super }
      end
    end

    module Link
      def create
        @confirmable = ChangedAddress.of_link(params[:confirmation_token])
        return super unless @confirmable
        return render_confirmation_success if @confirmable.confirm(by: Provisioning::EntrySession.user_of(request))

        render json: { message: @confirmable.errors.full_messages.to_sentence, redirect_url: '/' }, status: :unprocessable_entity
      end
    end

    # It names the address it goes to where Chatwoot's names the person, and
    # none that was asked for after it: whoever reads it may never have heard of
    # the one who asked, who chose both.
    module Letter
      def confirmation_instructions(record, token, opts = {})
        if Provisioning.enabled? && opts[:to].present?
          record = record.class.find(record.id)
          record.assign_attributes(name: opts[:to], unconfirmed_email: opts[:to])
        end
        super
      end
    end

    module ByOperator
      def update
        requested_resource.inclamo_changed_by_operator = true
        super
      end
    end
  end
end
