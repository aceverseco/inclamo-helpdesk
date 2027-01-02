# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The store app answers a wish to move the site of a website's account into
    # articles (capability website-account-agent-connection, contract in
    # docs/app-website-account.md, part 2). The wish is the one that stands
    # (SiteMove): its pages become articles (SiteArticles), or why there are none
    # is written down for the person to read. Everything or nothing, and once: the
    # account's row is locked, so the same answer that comes again, or twice at
    # once, changes nothing.
    class SitePages
      # The answer cannot be taken; `code` is the contract's.
      class Refused < StandardError
        STATUSES = { 'no_account' => :not_found, 'account_suspended' => :conflict, 'move_superseded' => :conflict }.freeze

        attr_reader :code

        def initialize(code)
          @code = code
          super
        end

        def status
          STATUSES.fetch(code)
        end
      end

      def initialize(account_id, payload)
        @account_id = account_id
        @payload = payload
      end

      # `taken`, `unreadable` or `existed`.
      def call
        account = Account.find_by(id: @account_id)
        raise Refused, 'no_account' unless account && WebsiteAccount.account?(account)
        raise Refused, 'account_suspended' unless account.active?

        move = SiteMove.of(account)
        move.with_lock do
          raise Refused, 'move_superseded' unless move.of_moment?(@payload.move_site)
          next 'existed' unless move.waiting?

          answer(move)
        end
      end

      private

      def answer(move)
        counts = @payload.read? ? SiteArticles.new(move, host: @payload.host, pages: @payload.pages).call : {}
        outcome = @payload.read? ? 'read' : 'unreadable'
        move.update!(answered_at: Time.current, outcome: outcome, site_host: @payload.host, reason: @payload.reason, leads_to: @payload.leads_to,
                     counts: counts, left_out: @payload.left_out, left_out_count: @payload.left_out_count)
        tell(move)
        @payload.read? ? 'taken' : 'unreadable'
      end

      # Numbers only: never a page, the site or a person.
      def tell(move)
        numbers = move.counts.merge('left out' => move.left_out_count).map { |what, number| "#{number} #{what}" }.join(', ')
        Rails.logger.info("[inclamo website accounts] account #{@account_id}, site pages: #{@payload.read? ? numbers : move.reason}")
      end
    end
  end
end
