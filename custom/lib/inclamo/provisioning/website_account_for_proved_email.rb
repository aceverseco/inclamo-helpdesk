# frozen_string_literal: true

module Inclamo
  module Provisioning
    # An account of a hosted helpdesk that belongs to a website and not to a
    # Shopify store (capability website-account), for a person whose email was
    # just proved to be theirs. Nothing is proved here and nobody is turned
    # away: a caller that has not proved the email must not call this.
    #
    # Made together or not at all, in one transaction: the user, when nobody
    # has the email; the account, named after the website's host, with them as
    # its administrator and with its limit of users; its website inbox
    # (WebsiteInbox); and the record of how it was made (WebsiteAccount), which
    # is what says that it is a website account. No letter is sent. A person
    # whose user never confirmed the email is made safe first (Claim).
    #
    # A person has one account of their own: one they are in without an
    # inviter, as the store app, a registration and this class make them. When
    # they have one, nothing is made and that one is answered. A membership
    # with an inviter does not count and stays as it is: anybody can add an
    # email that is not theirs, and its owner would land in a stranger's
    # account and never get their own.
    class WebsiteAccountForProvedEmail
      # Of a website account, its administrator included.
      USER_LIMIT = 5
      ATTEMPTS = 3

      # A password came with the email, and a user who confirmed that email
      # before is there: they have a password of their own, or another way in.
      # Nothing was made or changed.
      class ConfirmedBefore < StandardError; end

      # `outcome`: `made`, or `existed` when the person had an account of their
      # own, which `account` then is. `no_password`: no password signs the user
      # in yet, so whoever asked can give them a link to set one (PasswordLink).
      Result = Struct.new(:outcome, :account, :user, :no_password, keyword_init: true) do
        def made?
          outcome == 'made'
        end
      end

      # The person's own account, nil for none: the oldest, when there are
      # several. Joined, since a membership outlives an account deleted in the
      # operator's console for as long as the job that removes it waits.
      def self.own_account_of(user)
        AccountUser.joins(:account).where(user_id: user.id, inviter_id: nil).order(:account_id).first&.account
      end

      # `website_url` is the site's origin (WebsiteAddress), `language` a code
      # Chatwoot has. `name` is what a user made or made safe here is called
      # (PersonName), nil when nobody gave one. `terms` is the version and the
      # time of the terms the person accepted, `{ version:, accepted_at: }`; nil
      # only for the operator's command (WebsiteAccount). `password` is the one
      # the person chose along with proving the email, checked by the caller
      # against the helpdesk's rules. It is given to a user made or made safe
      # here, and to nobody else (ConfirmedBefore).
      def initialize(email:, website_url:, language:, made_via:, name: nil, terms: nil, password: nil) # rubocop:disable Metrics/ParameterLists
        @email = email.strip.downcase
        @name = PersonName.of(name, @email)
        @website_url = website_url
        @language = language
        @made_via = made_via
        @terms = terms || {}
        @password = password
      end

      # Safe to repeat and safe to run twice at once. A block given is called in
      # the transaction once it is known that an account is to be made: a caller
      # that may not make it now raises there, and nothing is left.
      def call(&)
        attempts = 0
        begin
          attempts += 1
          result, claimed = ActiveRecord::Base.transaction(requires_new: true) { find_or_make(&) }
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
          # Another attempt made the user first: it has committed by the time we
          # are refused, so find what it made.
          retry if user_made_first?(e) && attempts < ATTEMPTS
          raise
        end
        Claim.record(claimed, account_id: result.account.id)
        tell(result)
        result
      end

      private

      # The user's row is locked until the transaction ends, so a second attempt
      # for the same person waits here and then finds the account of the first.
      def find_or_make
        user, no_password, claimed = NewAccount.administrator(email: @email, name: @name)
        if @password
          raise ConfirmedBefore unless no_password

          no_password = !give_password(user)
        end
        own = self.class.own_account_of(user)
        unless own
          yield if block_given?
          made = make(user)
        end
        [Result.new(outcome: made ? 'made' : 'existed', account: made || own, user: user, no_password: no_password), claimed]
      end

      # Not validated, as in Claim: an old user may not pass today's other rules.
      def give_password(user)
        user.password = @password
        user.save!(validate: false)
      end

      # Named after the host in the letters people write it with.
      def make(user)
        account = NewAccount.build(user, name: SiteHost.shown(URI.parse(@website_url).host), locale: @language)
        # Without Chatwoot's first-run questions: the account has its name, its
        # language and its inbox, and the dashboard opens on it.
        account.update!(custom_attributes: account.custom_attributes.except('onboarding_step'))
        UserLimit.write!(account, USER_LIMIT)
        WebsiteInbox.create!(account, website_url: @website_url, store: false)
        WebsiteAccount.create!(account: account, user: user, made_via: @made_via, language: account.locale, mailbox_digest: Mailbox.digest(@email),
                               terms_version: @terms[:version], terms_accepted_at: @terms[:accepted_at])
        account
      end

      # A user with the email, refused by the unique index, or by the model when
      # the other attempt committed between our look and our insert.
      def user_made_first?(error)
        return true if error.is_a?(ActiveRecord::RecordNotUnique)

        error.record.is_a?(User) && error.record.errors.of_kind?(:email, :taken)
      end

      # Numbers only: never the email, the name or the website.
      def tell(result)
        Rails.logger.info("[inclamo] website account #{result.outcome}: account #{result.account.id}, user #{result.user.id}, by #{@made_via}")
      end
    end
  end
end
