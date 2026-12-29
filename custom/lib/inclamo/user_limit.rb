# frozen_string_literal: true

module Inclamo
  # How many users an account may have (capability app-provisioned-account,
  # "The app sets how many users an account may have"). The store app sends
  # the limit of the store's plan as `userLimit` in the store's `PUT`; the
  # helpdesk keeps it in the account's `limits` under `agents`, which
  # Chatwoot's own check of a new user reads through Account#usage_limits
  # (Custom::Account; AgentBuilder#can_add_agent? and the bulk invitation of
  # Api::V1::Accounts::AgentsController). An account that belongs to a website
  # starts with one of its own (Provisioning::WebsiteAccountForProvedEmail). An
  # account without it has no limit of its own.
  #
  # Every user of the account counts, administrators and agents alike; agent
  # bots are not users and do not count. When a person is invited, those who were
  # and have not answered count too (Invitation.ask). An account that already has
  # more users than its limit keeps every one of them: only adding another is
  # refused, until users are removed or the limit is raised.
  module UserLimit
    KEY = 'agents'
    RANGE = (1..1000)

    module_function

    # The account's limit, or nil when it has none.
    def of(account)
      value = limits_of(account)[KEY]
      value if value.is_a?(Integer) && value.positive?
    end

    # Keeps `limit` as the account's limit; nil removes it.
    def write!(account, limit)
      limits = limits_of(account).except(KEY)
      limits[KEY] = limit if limit
      account.update!(limits: limits) unless limits == account.limits
    end

    # The account's `limits`, read as empty when the column holds no object
    # (nil, or a value set by hand that is not one), so a malformed value
    # gives no limit and the next write replaces it.
    def limits_of(account)
      limits = account.limits
      limits.is_a?(Hash) ? limits : {}
    end

    # Whether one more user fits, as Chatwoot's own check counts.
    def room?(account)
      account.usage_limits[:agents] > account.account_users.count
    end

    # What a person who tried to add a user is told, in the account's
    # language: the plan's limit and the way to more users. An account that
    # belongs to a website has no Shopify admin to choose a plan in, so it is
    # told in words of its own, and without them in those that name no plan. One
    # that waits for people to answer is told that they count.
    def refusal_text(account)
      return full(account) unless account && Invitation.waiting.exists?(account_id: account.id)

      "#{full(account)} #{I18n.t('inclamo.user_limit.waiting_too')}"
    end

    def full(account)
      limit = of(account) if account
      return I18n.t('inclamo.user_limit.reached') unless limit
      return I18n.t('inclamo.user_limit.reached_plan', count: limit) unless WebsiteAccount.account?(account)

      I18n.t('inclamo.user_limit.reached_website', count: limit, default: :'inclamo.user_limit.reached')
    end

    # Chatwoot refuses a new user over the limit with its own text, "Account
    # limit exceeded. Please purchase more licenses", which its pages show as
    # is. Prepended to AgentBuilder::LimitExceededError
    # (custom/config/overlay.rb), so every refusal carries ours instead.
    # Exception#message, #inspect and interpolation all read #to_s.
    module RefusalText
      def to_s
        UserLimit.refusal_text(Current.account)
      end
    end
  end
end
