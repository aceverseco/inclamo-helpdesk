# frozen_string_literal: true

module Inclamo
  module Shopify
    # Everything the "Orders" section of a conversation shows, in one answer.
    # The state says what the section is: not_connected, broken, unavailable
    # (the store did not answer; with the reason store_data_unavailable when
    # the store app gave no key and the last one has ended), refused (the
    # store does not give the app its orders or customers), limited,
    # no_identifier, none, ambiguous or matched.
    class Panel
      def initialize(account:, conversation:, account_user:)
        @account = account
        @conversation = conversation
        @account_user = account_user
        @record = ShopifyConnection.find_by(account_id: account.id)
      end

      # With `after`, a further page of orders: what the first read settled
      # and refreshed is not read again.
      def as_json(after: nil)
        base = { viewer: viewer, connection: connection, can: can,
                 ai_proposals_enabled: AiConnection.active.exists?(account_id: @account.id) || AiProposal.exists?(account_id: @account.id, conversation_id: @conversation.id) }
        # A TikTok Shop conversation's orders are TikTok's (Inclamo::TiktokShop::Panel):
        # nothing of the store is read or settled for it.
        return base.merge(state: 'tiktok_shop') if Inclamo::TiktokShop::Mapping.tiktok_conversation?(@conversation)
        return base.merge(state: 'not_connected') unless @record
        return base.merge(state: 'broken') if @record.broken?
        return base.merge(body(after)) if after

        OrderActionRunner.new(account: @account, account_user: @account_user, conversation: @conversation, connection: @record).settle_open!
        base.merge(body(after)).merge(marked_order).merge(open_actions)
      rescue Error::ConnectionBroken, Error::Unauthorized
        base.merge(connection: connection, state: 'broken')
      rescue Error::QueryError => e
        # Shopify refuses orders and customers to an app with no distribution
        # method, but only once the store has some: a store that was empty when
        # it was connected starts refusing later.
        base.merge(state: e.access_denied? ? 'refused' : 'unavailable', reason: 'query_error')
      rescue Error => e
        base.merge(state: 'unavailable', reason: e.class.name.demodulize.underscore)
      end

      def viewer
        permissions = ActionPermissions.for(@account_user)
        can_give = permissions['discount']
        { administrator: @account_user&.administrator? || false, can_act_on_orders: ActionPermissions::ORDER_ACTIONS.any? { |action| permissions[action] },
          permissions: permissions,
          can_give_discounts: can_give, discount_presets: can_give ? DiscountPreset.where(account_id: @account.id).ordered.map(&:as_json) : [] }
      end

      # What this member may change from the panel, decided by the role and the
      # scopes of the app. The server checks again on every request.
      def can
        permissions = ActionPermissions.for(@account_user)
        marks = %w[order_tags order_note customer_tags customer_note].index_with do |action|
          @record.present? && @record.working? && permissions[action] && @record.unavailable_reason(action).nil?
        end
        marks.symbolize_keys.merge(order_marks: marks['order_tags'] || marks['order_note'], customer_marks: marks['customer_tags'] || marks['customer_note'])
      end

      def connection
        return { connected: false, encryption_configured: Chatwoot.encryption_configured? }.merge(through_app) unless @record

        {
          connected: true, status: @record.status, shop_name: @record.shop_name, shop_domain: @record.shop_domain,
          shop_currency: @record.shop_currency, customer_data: @record.customer_data_mode, actions: @record.actions_report,
          # Whether the catalogue can be searched, for "Insert product" (any agent).
          products_readable: ProductSearch.new(@record).missing_scopes.empty?,
          auth_kind: @record.auth_kind, broken_reason: @record.broken_reason, scopes: @record.scopes,
          last_checked_at: @record.last_checked_at, renewed_at: @record.renewed_at
        }.merge(through_app)
      end

      # Whether the store app provisioned the account, so its connection is the
      # app's, and whether it can be made through the app now.
      def through_app
        @through_app ||= begin
          row = AppConnection.row_of(@account.id)
          { managed_by_app: row.present?, through_app: AppConnection.available?(row) }
        end
      end

      # With the values of the reply variables, for the dashboard's editor.
      def present_order(node)
        OrderPresenter.new(node, shop_domain: @record.shop_domain).as_json.merge(variables: OrderVariables.new(node).to_h)
      end

      private

      def reader
        @reader ||= OrderReader.new(@record)
      end

      # The order this conversation is about, read again so that its attributes
      # on the conversation stay current. Cleared when the store no longer has it.
      def marked_order
        marker = ConversationOrder.new(@conversation, connection: @record)
        return { marked_order: nil } if marker.marked_id.blank?

        node = reader.order(marker.marked_id)
        if node.nil?
          marker.clear!
          return { marked_order: nil }
        end
        marker.mark!(node)
        { marked_order: present_order(node) }
      end

      # Actions of this conversation that are not settled yet: a cancellation
      # the store is still working on, or an attempt whose answer was lost.
      # With what the dialog of one needs to send it again.
      def open_actions
        records = OrderAction.unsettled.where(account_id: @account.id, conversation_id: @conversation.id).order(:id)
        { open_actions: records.map { |record| record.as_json.merge(again: OrderActionRunner.again(record)) } }
      end

      # Orders the customer has not paid yet, made from the helpdesk, with one
      # made moments ago even before the store's search shows it; nil when
      # the store did not give them, so that the rest of the panel still shows.
      def awaiting_payment(customer_id)
        return [] if @record.unavailable_reason('new_order')

        just_made = Actions::NewOrder.just_made(@account.id, customer_id)
        reader.awaiting_payment(customer_id, just_made: just_made).map { |node| Actions::NewOrder.present_awaiting(node, shop_domain: @record.shop_domain) }
      rescue Error::QueryError, Error::Timeout, Error::Unavailable, Error::Throttled
        nil
      end

      def body(after)
        match = CustomerMatcher.new(reader, @conversation.contact, limited: @record.customer_data_limited?).call
        return { state: match.state, candidates: match.candidates } unless match.state == 'matched'

        customer = reader.customer_with_orders(match.customer_id, after: after)
        # A remembered customer may have been deleted or merged at the store.
        return { state: 'none', candidates: [], stale_choice: true } unless customer

        # The facts automation rules use follow what the store says now.
        CustomerFacts.new(@conversation, connection: @record).write!(CustomerFacts.of(customer))
        orders = customer['orders'] || {}
        matched = {
          state: 'matched', candidates: [],
          customer: CustomerMatcher.candidate(customer).merge(tags: Array(customer['tags']), note: customer['note'].presence),
          orders: Array(orders['nodes']).map { |node| present_order(node) },
          page: { has_more: orders.dig('pageInfo', 'hasNextPage') || false, cursor: orders.dig('pageInfo', 'endCursor') }
        }
        # A further page is only more orders: what awaits payment is shown already.
        after ? matched : matched.merge(awaiting_payment: awaiting_payment(customer['id']))
      end
    end
  end
end
