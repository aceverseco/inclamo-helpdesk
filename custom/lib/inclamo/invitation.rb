# frozen_string_literal: true

module Inclamo
  # A person who is a user already is asked before they become a member of an
  # account (capability account-invitation). On a hosted installation anybody can
  # have an account and add whom they like to it, and what an account decides for
  # its members, such as a second factor, holds for them wherever they work. So
  # an administrator who adds them (Custom::AgentBuilder) makes an invitation, and
  # the person's own press of a button on the page of its letter's link makes the
  # membership (InvitationController).
  #
  # Redis holds one for an account and a person, for LIFETIME: a new one takes
  # the place of the old, whose link is over with it. The link is the
  # invitation's name with this installation's signature, so nothing that Redis,
  # the queue or a log holds opens it, and a letter that is sent again has the
  # same one. The invitation is gone once it was accepted, and when the person
  # leaves the account (Custom::Concerns::AccountUser): no letter brings back
  # whom an administrator removed.
  class Invitation
    PATH = '/inclamo/invitation'
    LIFETIME = 7.days
    KEY = 'INCLAMO_INVITATION::%<account_id>d::%<user_id>d'
    # What the administrator chose, as the membership will have it.
    MEMBERSHIP = %w[inviter_id role availability auto_offline].freeze

    attr_reader :name, :account_id, :user_id

    class << self
      # `membership` is the one the person is asked to say yes to, not saved.
      def ask(membership)
        nonce = SecureRandom.hex(16)
        held = membership.attributes.slice(*MEMBERSHIP).merge(nonce: nonce, mailbox: Provisioning::Mailbox.digest(membership.user.email))
        ::Redis::Alfred.set(key(membership.account_id, membership.user_id), held.to_json, ex: LIFETIME.to_i)
        new([membership.account_id, membership.user_id, nonce].join(':'))
      end

      # Nil for what this installation did not sign.
      def of_link(secret)
        name = signature.verified(secret)
        new(name) if name
      end

      def withdraw(account_id, user_id)
        ::Redis::Alfred.delete(key(account_id, user_id))
      end

      def key(account_id, user_id)
        format(KEY, account_id: account_id, user_id: user_id)
      end

      def signature
        ActiveSupport::MessageVerifier.new(Rails.application.key_generator.generate_key('inclamo/invitation', 32),
                                           digest: 'SHA256', serializer: JSON, url_safe: true)
      end

      # One line for a letter and for each press of the button: the outcome and
      # the numbers. Never an e-mail, a name or a link.
      def note(outcome, invitation = nil)
        line = ["outcome: #{outcome}"]
        line.push("account: #{invitation.account_id}", "user: #{invitation.user_id}") if invitation
        Rails.logger.info("[inclamo invitation] #{line.join(', ')}")
      end
    end

    def initialize(name)
      @name = name
      @account_id, @user_id, @nonce = name.split(':')
    end

    def link
      "#{PATH}/#{self.class.signature.generate(name)}"
    end

    def account
      @account ||= ::Account.find_by(id: account_id)
    end

    def user
      @user ||= ::User.find_by(id: user_id)
    end

    def inviter
      @inviter ||= ::User.find_by(id: held['inviter_id'])
    end

    def role
      held['role']
    end

    # The one the person chose in their profile, else the account's; English when
    # there are no words in it.
    def language
      ([user&.ui_settings&.dig('locale'), account&.locale] & WebsiteSignUp::Language::ALL).first || WebsiteSignUp::Language::ALL.first
    end

    # Why it cannot be accepted now, nil when it can. A person who is in the
    # account already has nothing to accept, and one who finds it full may come
    # back while the link works; :gone is for good.
    def obstacle
      return :member if AccountUser.exists?(account_id: account_id, user_id: user_id)
      return :gone unless stands?

      :no_room unless UserLimit.room?(account)
    end

    # The person's yes. All of it is asked again here, under the lock Chatwoot
    # adds a person under, so of two presses one makes the membership. The
    # obstacle, or :accepted.
    def accept
      return :gone unless account

      outcome = account.with_lock do
        @held = @user = nil
        obstacle || (join && :accepted)
      end
      self.class.withdraw(account_id, user_id) if outcome == :accepted
      outcome
    end

    private

    # What Redis has of it; nil when it is over or another took its place.
    def held
      @held ||= ::Redis::Alfred.get(self.class.key(account_id, user_id)).then do |raw|
        kept = JSON.parse(raw) if raw
        kept if kept && kept['nonce'] == @nonce
      end
    end

    def stands?
      held && account&.active? && still_theirs? && inviter_in_charge?
    end

    # The letter went to the e-mail the person had then.
    def still_theirs?
      user&.confirmed? && Provisioning::Mailbox.digest(user.email) == held['mailbox']
    end

    def inviter_in_charge?
      AccountUser.administrator.exists?(account_id: account_id, user_id: held['inviter_id'])
    end

    def join
      AccountUser.create!(account: account, user: user, **held.slice(*MEMBERSHIP))
    end
  end
end
