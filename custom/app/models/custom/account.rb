# frozen_string_literal: true

# The account's own limit of users, when the store app gave it one
# (Inclamo::UserLimit), in place of the installation's. Chatwoot's Community
# Edition answers every account with ChatwootApp.max_limit and leaves
# `accounts.limits` to its Enterprise edition, which this product never ships;
# Chatwoot's check of a new user (AgentBuilder) reads what this answers.
#
# Prepended through Chatwoot's extension hook,
# `Account.prepend_mod_with('Account')` (app/models/account.rb:247).
module Custom::Account
  def usage_limits
    limit = Inclamo::UserLimit.of(self)
    limit ? super.merge(agents: limit) : super
  end
end
