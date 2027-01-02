# frozen_string_literal: true

module Inclamo
  module WebsiteAccountNotices
    # What the store app's answer to one request means, by the tables of
    # docs/app-website-account.md. Only an answer that names this account and
    # the state that was sent counts as told, or one that says the app holds
    # nothing of an account that is suspended or gone. A page of something in
    # front of the app does not, whatever its status.
    class Reading
      LATER = 1.hour
      LONGEST_WAIT = 1.day
      # The refusals a repeat does not cure, whatever happens to the account.
      STOPS = ['account_has_merchant', 'account_mismatch', WebsiteAccountNotice::ERASED_THERE].freeze
      # What the app may say of each field it read.
      WORDS = { site_url: %w[taken none refused], articles: %w[taken refused], move_site: %w[taken none] }.freeze
      AGENT_STATES = %w[off paused starting answers].freeze
      # Whose limit a pause comes from: the account's own tickets, its own replies of
      # the AI, or the one limit of all free accounts.
      PAUSED_BY = %w[account replies everyone].freeze
      ALLOWANCES = %i[tickets voice_minutes].freeze

      # Why it does not count as told; nil when it does. The app's own code, or
      # one of ours: no_answer, http_404 and the like for an answer without a
      # code, redirect, and unreadable, other_account and other_state for a
      # success that confirms nothing.
      attr_reader :code

      # `answer` is a Provisioning::AppRequest::Answer, nil when there was none.
      def initialize(answer, account_id:, state:)
        @answer = answer
        @account_id = account_id
        @state = state
        @code = read
      end

      def told?
        code.nil?
      end

      def stopped?
        status == 409 && STOPS.include?(code)
      end

      # The app has erased the account, which is all there is to confirm of one
      # that is gone here.
      def erased_there?
        stopped? && code == WebsiteAccountNotice::ERASED_THERE
      end

      # The app holds an account as active that is gone here: it is to hear of
      # the suspension first.
      def suspend_first?
        status == 409 && code == 'account_active' && @state == 'erased'
      end

      # Nothing was answered, or a failure that names no time: the app may be back
      # at any moment.
      def away?
        @answer.nil? || (server_error? && !asks_to_wait?)
      end

      # Whether to ask again at once: nothing was answered, or nothing that
      # names a reason or a time.
      def try_again?
        !told? && (away? || status.between?(200, 399))
      end

      # How long the next attempt waits: never less than the app named, and a
      # day at most.
      def wait
        return 0.seconds if told? || suspend_first? || taken_already?

        named = @answer ? @answer.retry_after.to_i : 0
        [asks_to_wait? ? named : [named, LATER.to_i].max, LONGEST_WAIT.to_i].min.seconds
      end

      # Whether the wait is one the app named, whatever it refused with.
      def named_time?
        @answer&.retry_after.present?
      end

      # Whether a person has to know. Not for an app that is away for a while:
      # that is seen when an account has waited for a day.
      def alarm?
        !(told? || @answer.nil? || server_error? || asks_to_wait? || taken_already?)
      end

      # The outcome that is recorded (ProvisioningEvent).
      def outcome
        return "notice_#{@state}" if told?
        return 'notice_no_answer' if @answer.nil?

        status.between?(200, 399) ? "notice_invalid:#{code}" : "notice_refused:#{code}"
      end

      def status
        @answer&.status
      end

      # Whether the app is done with what it was sent, the names of the fields.
      # Not when it says nothing of one: it does not read it yet, or does not serve
      # the account.
      def read?(sent)
        holds_nothing? || WORDS.slice(*sent).all? { |field, words| words.include?(fields[field.to_s]) }
      end

      def refused?(field)
        told? && fields[field.to_s] == 'refused'
      end

      # Whether the answer sets the account's limit of users, as the app's own
      # request for a store does (`userLimit`): a number, or null for none.
      def user_limit?
        told? && fields.key?('userLimit')
      end

      def user_limit
        fields['userLimit']
      end

      def user_limit_reads?
        user_limit.nil? || (user_limit.is_a?(Integer) && UserLimit::RANGE.cover?(user_limit))
      end

      # How the app's side of the AI agent is doing, and until when and by whose
      # limit it is paused; nil when the app says nothing of it that reads. A pause
      # that names no limit, or one unknown here, is a pause all the same.
      def agent
        said = part('agent')
        return unless said && AGENT_STATES.include?(said['state'])

        read = { state: said['state'], until: moment(said['until']), paused_by: nil }
        return read unless read[:state] == 'paused'

        read.merge(paused_by: PAUSED_BY.find { |limit| limit == said['paused_by'] }) if read[:until]
      end

      # What is used of the month, and of how much; nil as above. An app that says
      # nothing of the AI's replies, or not in numbers, leaves only those out.
      def allowance
        said = part('allowance')
        read = ALLOWANCES.index_with { |what| numbers(said && said[what.to_s]) }
        read.merge({ replies: numbers(said['replies']) }.compact) if read.values.all?
      end

      private

      def part(name)
        fields[name] if told? && fields[name].is_a?(Hash)
      end

      def numbers(said)
        read = { used: said['used'], of: said['of'] } if said.is_a?(Hash)
        read if read&.values&.all? { |number| number.is_a?(Integer) && !number.negative? }
      end

      def moment(text)
        Time.iso8601(text).utc if text.is_a?(String)
      rescue ArgumentError
        nil
      end

      def read
        return 'no_answer' if @answer.nil?
        return confirmation if status.between?(200, 299)
        return 'redirect' if status.between?(300, 399)

        @answer.code || "http_#{status}"
      end

      def confirmation
        said = fields['state'] || fields['outcome']
        return 'unreadable' unless fields['contract'] == Provisioning::CONTRACT && fields['account_id'].is_a?(Integer) && said
        return 'other_account' unless fields['account_id'] == @account_id

        'other_state' unless fields['state'] == @state || holds_nothing?
      end

      # An app that holds nothing names no state.
      def holds_nothing?
        @state != 'active' && fields['state'].nil? && %w[none erased].include?(fields['outcome'])
      end

      def fields
        @answer ? @answer.fields : {}
      end

      def server_error?
        status.to_i >= 500
      end

      # Busy for a time it names, which is no refusal of what it was told.
      def asks_to_wait?
        named_time? && (status == 429 || server_error?)
      end

      # The very copy of a request, which only a new time makes another one.
      def taken_already?
        status == 409 && code == 'request_id_reused'
      end
    end
  end
end
