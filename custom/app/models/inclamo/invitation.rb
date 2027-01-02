# frozen_string_literal: true

# The one way into somebody's account on a hosted installation, for a person who
# is a user here and for one who is not (capability account-invitation). Anybody
# can have an account there and add whom they like to it, and what an account
# decides for its members, such as a second factor, holds for them wherever they
# work. So whom an administrator adds (Custom::AgentBuilder) is asked: they get a
# letter, and their own press of a button on the page of its link makes the
# membership (Answer, InvitationController).
#
# The table has one for an account and an address, for LIFETIME: a new one takes
# the place of the old, whose link is over with it. The link is the row's `nonce`
# with this installation's signature, so nothing the database, the queue or a log
# holds opens it, and a letter that is sent again has the same one. Whose user the
# address is, if anybody's, is asked at each look and not kept.
#
# `user` is who said yes, or came into the account another way meanwhile
# (Custom::Concerns::AccountUser): their link leads on to the account until they
# leave it, and then the row goes, so no letter brings back whom an administrator
# removed. The row goes with the account and with the inviter too, and with the
# user of its address (Addressee), unless that one goes only because no account
# has them any more or because the store whose account they were in is erased.
class Inclamo::Invitation < ApplicationRecord
  PATH = '/inclamo/invitation'
  LIFETIME = 7.days
  # What the inviter chose, as the membership will have it.
  PLACE = %w[role availability auto_offline].freeze

  belongs_to :account
  belongs_to :inviter, class_name: 'User'
  belongs_to :user, optional: true

  enum :role, AccountUser.roles
  enum :availability, AccountUser.availabilities

  scope :expired, -> { where(created_at: ..LIFETIME.ago) }
  # Those that can be answered: nobody did, and whoever invited is in charge
  # still.
  scope :waiting, lambda {
    where(user_id: nil, created_at: LIFETIME.ago..)
      .where(AccountUser.administrator.where('account_users.account_id = inclamo_invitations.account_id')
                                      .where('account_users.user_id = inclamo_invitations.inviter_id').arel.exists)
  }

  # Included in User (custom/config/overlay.rb): with a person their address goes.
  # Not with one whom their last account removed (RemovedAgentJob) or whose store
  # was erased (Erasure::Store): whoever else asks them waits for an answer still,
  # and has it from a new person.
  module Addressee
    extend ActiveSupport::Concern

    included do
      attr_accessor :asked_still

      before_destroy(if: -> { !asked_still && Inclamo::Invitation.kept? }) { Inclamo::Invitation.where(email: email).delete_all }
    end
  end

  class << self
    # Until the migrations of a new version have run there may be no table, and
    # nobody was asked then either: people come and go as before. The database is
    # asked, not the model, which would remember that until the process starts
    # again.
    def kept?
      connection.table_exists?(table_name)
    end

    # Asks the person with that address, as an administrator wants it. Refused as
    # Chatwoot's own way of adding refuses: a full account, one who is in it, an
    # address that is none, and the account's letters of the day; and, whoever the
    # person is, where no mail can leave (NoMail). `place` is what PLACE names and
    # the inviter's name for the person; what is not given is what a membership
    # starts with.
    def ask(account:, inviter:, email:, **place)
      address = Inclamo::WebsiteSignUp::Form.new('email' => email).email_address
      refuse(email, :invalid) unless address
      refuse_without_mail unless Inclamo::WebsiteSignUp.mail?

      account.with_lock do
        raise AgentBuilder::LimitExceededError unless room_beside?(address, account)

        refuse(address, :taken) if AccountUser.joins(:user).exists?(account_id: account.id, users: { email: address })
        raise CustomExceptions::Account::EmailLimitExceeded.new({}) unless account.reserve_email_send_capacity

        put(account, address, inviter: inviter, **place)
      end
    end

    # Nil for what this installation did not sign, and for one that is no more.
    def of_link(secret)
      nonce = signature.verified(secret)
      find_by(nonce: nonce) if nonce
    end

    def signature
      ActiveSupport::MessageVerifier.new(Rails.application.key_generator.generate_key('inclamo/invitation', 32),
                                         digest: 'SHA256', serializer: JSON, url_safe: true)
    end

    # One line for a letter and for each press of the button: the outcome and
    # the numbers. Never an e-mail, a name or a link.
    def note(outcome, invitation = nil)
      line = ["outcome: #{outcome}"]
      line << "account: #{invitation.account_id}" if invitation
      person = invitation&.user_id || invitation&.person&.id
      line << "user: #{person}" if person
      Rails.logger.info("[inclamo invitation] #{line.join(', ')}")
    end

    private

    # The members and the others who are asked: a small account cannot write to a
    # crowd. At the yes the members alone count (#obstacle).
    def room_beside?(address, account)
      others = waiting.where(account_id: account.id).where.not(email: address)
      account.usage_limits[:agents] > account.account_users.count + others.count
    end

    # In place of an earlier one, whose link is over then. While the mailbox
    # takes no letter of this account's (LetterTurn) the earlier one stands;
    # without one the letter waits for its turn.
    def put(account, address, inviter:, **place)
      turn = Inclamo::Invitation::LetterTurn.new(address, account.id)
      asked = waiting.where(account_id: account.id).find { |one| Inclamo::Provisioning::Mailbox.same?(one.email, address) }
      return asked if asked && turn.time.future?

      where(account_id: account.id, email: address).delete_all
      turn.take
      create!(account: account, email: address, inviter: inviter, nonce: SecureRandom.hex(16), letter_at: turn.time, **place.compact,
              name: Inclamo::Provisioning::PersonName.read(place[:name])).tap(&:send_letter)
    end

    # By the settings alone: no mail server is asked while a person waits. What a
    # server does not take is seen later (LetterJob#give_up).
    def refuse_without_mail
      NoMail.tell
      raise NoMail
    end

    def refuse(email, reason)
      invitation = new(email: email)
      invitation.errors.add(:email, reason)
      raise ActiveRecord::RecordInvalid, invitation
    end
  end

  # The same once more, by an administrator who may be another than the first.
  def ask_again(inviter)
    self.class.ask(account: account, inviter: inviter, email: email, name: name, **slice(*PLACE).symbolize_keys)
  end

  def letter_waits?
    letter_at.future?
  end

  # At its time (LetterTurn).
  def send_letter
    LetterJob.set(wait_until: (letter_at if letter_waits?)).perform_later(nonce)
    self.class.note(:letter_waits, self) if letter_waits?
  end

  def link
    "#{PATH}/#{self.class.signature.generate(nonce)}"
  end

  # The user of the address, nil when it is nobody's. Looked up each time.
  def person
    User.from_email(email)
  end

  # Whether they prove themselves here already. Anybody else gives a name and a
  # password with the yes.
  def known?
    person&.confirmed? || false
  end

  # The one the person chose in their profile, else the account's; English when
  # there are no words in it.
  def language
    languages = Inclamo::WebsiteSignUp::Language::ALL
    ([person&.ui_settings&.dig('locale'), account.locale] & languages).first || languages.first
  end

  # Why it cannot be accepted now, nil when it can. A person who is in the
  # account already has nothing to accept, and one who finds it full may come
  # back while the link works; :gone is for good.
  def obstacle
    return :member if AccountUser.exists?(account_id: account_id, user_id: [user_id, person&.id].compact)
    return :gone unless account.active? && self.class.waiting.exists?(id)

    :no_room unless Inclamo::UserLimit.room?(account)
  end

  # What the membership starts with.
  def membership
    slice(:account_id, :inviter_id, *PLACE)
  end
end
