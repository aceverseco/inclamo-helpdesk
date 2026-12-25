# frozen_string_literal: true

module Inclamo
  module Meta
    # Comments under the posts and Reels of a source (capability
    # meta-comment-access): who is offered them, what they may be, what an
    # administrator decides about them and what Meta must allow for them.
    module Comments
      # The accounts that may set comments up: ids separated by commas, or `*`;
      # empty by default. Until Meta approves the permissions, only people with
      # a role in the installation's Facebook app can grant them.
      ACCOUNTS_VARIABLE = 'INCLAMO_META_COMMENT_ACCOUNTS'

      # The kinds of comments an administrator decides about, and the decisions:
      # a person checks the reply first, or it is sent by itself.
      CHOSEN = %w[product_question link_request].freeze
      CHOICES = %w[draft automatic].freeze
      # The other kinds, which nobody chooses for: the team answers, or nobody does.
      # A `team_request` asks for a person, or speaks to the store's team itself.
      FIXED = { 'complaint' => 'staff', 'criticism' => 'staff', 'insult' => 'staff', 'team_request' => 'staff', 'spam' => 'skip' }.freeze
      # What an administrator lets happen to a question of the chosen kinds that
      # the AI has no answer to: the team gets it, or nobody is called.
      NO_ANSWER = %w[staff skip].freeze

      # The permissions without which comments do not come in, and those without
      # which nothing can be answered or hidden.
      RECEIVE = {
        'facebook' => %w[pages_manage_metadata pages_read_engagement pages_read_user_content],
        'instagram' => %w[pages_manage_metadata pages_read_engagement instagram_basic instagram_manage_comments]
      }.freeze
      ANSWER = {
        'facebook' => %w[pages_read_user_content pages_manage_engagement],
        'instagram' => %w[instagram_basic instagram_manage_comments]
      }.freeze
      # Without it no private message can be answered.
      MESSAGING = 'pages_messaging'
      # What private messages of a source need to come in and be answered.
      PRIVATE_MESSAGES = {
        'facebook' => ['pages_manage_metadata', MESSAGING],
        'instagram' => %w[pages_manage_metadata instagram_basic instagram_manage_messages]
      }.freeze
      # Everything the login of the comments page asks for: what every
      # connection of a Page asks for, and the three for comments.
      PERMISSIONS = %w[pages_manage_metadata business_management pages_messaging pages_show_list pages_read_engagement instagram_basic
                       instagram_manage_messages pages_read_user_content pages_manage_engagement instagram_manage_comments].freeze

      module_function

      def offered_to?(account_id)
        offered.include?('*') || offered.include?(account_id.to_s)
      end

      def any_offered?
        offered.any?
      end

      def offered
        ENV.fetch(ACCOUNTS_VARIABLE, '').split(',').map(&:strip).compact_blank
      end

      # Whether this helpdesk can take comments in: Meta signs its notices with
      # the secret of the installation's Facebook app, and says what a Page's
      # access allows to that app alone. Without one nothing is set up and no
      # Page is asked for its comments.
      def receiver_ready?
        Meta.app_token.present?
      end

      # What happens to every kind of comment after this choice for the two
      # that can be chosen for; nil when it is not such a choice.
      def modes(choice)
        return unless choice.is_a?(Hash) && choice.keys.sort == CHOSEN.sort && choice.values.all? { |one| CHOICES.include?(one) }

        CHOSEN.index_with { |kind| choice[kind] }.merge(FIXED)
      end
    end
  end
end
