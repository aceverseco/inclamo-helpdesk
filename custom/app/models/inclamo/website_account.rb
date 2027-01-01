# frozen_string_literal: true

# The record of an account that belongs to a website and not to a Shopify store
# (capability website-account), and what says that it is one: how it was made,
# who for, and which version of the terms they accepted when. Written once, by
# Inclamo::Provisioning::WebsiteAccountForProvedEmail. Never an email, a name
# or a network address. `mailbox_digest` is what one mailbox is known again by
# under another spelling of its address (Inclamo::Provisioning::Mailbox).
#
# The database removes it with its account and empties `user_id` when the user
# is deleted, whose mailbox is forgotten then too (Owner): the account stays a
# website account.
class Inclamo::WebsiteAccount < ApplicationRecord
  # Signed up with Google, signed up by a letter, or made by the operator's
  # command. Only for the last did nobody accept the terms.
  WAYS = %w[google email operator].freeze

  belongs_to :account
  belongs_to :user, optional: true

  validates :made_via, inclusion: { in: WAYS }
  validates :language, presence: true
  validates :terms_version, :terms_accepted_at, presence: true, unless: :by_operator?
  validates :terms_version, :terms_accepted_at, absence: true, if: :by_operator?

  # Included in User (custom/config/overlay.rb).
  module Owner
    extend ActiveSupport::Concern

    included do
      before_destroy { Inclamo::WebsiteAccount.where(user_id: id).update_all(mailbox_digest: nil) } # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def self.account?(account)
    exists?(account_id: account.id)
  end

  # Whether it is a user who made a website account for themselves.
  def self.signed_up?(person)
    person.is_a?(User) && where.not(made_via: 'operator').exists?(user_id: person.id)
  end

  # The website account the mailbox has, under whatever spelling of its address,
  # nil for none. Only an account that is still there and whose user is still in
  # it counts, and only while that user's address is of this mailbox: one who
  # moved to another address took the account with them.
  def self.of_mailbox(email)
    rows = joins(:account).includes(:user).where(mailbox_digest: Inclamo::Provisioning::Mailbox.digest(email)).order(:account_id)
    rows.find { |row| row.of_user_with?(email) }
  end

  def of_user_with?(email)
    user.present? && Inclamo::Provisioning::Mailbox.same?(user.email, email) && AccountUser.exists?(account_id: account_id, user_id: user_id)
  end

  def by_operator?
    made_via == 'operator'
  end
end
