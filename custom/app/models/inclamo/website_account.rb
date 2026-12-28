# frozen_string_literal: true

# The record of an account that belongs to a website and not to a Shopify store
# (capability website-account), and what says that it is one: how it was made,
# who for, and which version of the terms they accepted when. Written once, by
# Inclamo::Provisioning::WebsiteAccountForProvedEmail. Never an email, a name
# or a network address.
#
# The database removes it with its account and empties `user_id` when the user
# is deleted: the account stays a website account.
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

  def self.account?(account)
    exists?(account_id: account.id)
  end

  def by_operator?
    made_via == 'operator'
  end
end
