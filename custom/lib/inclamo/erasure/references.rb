# frozen_string_literal: true

module Inclamo
  module Erasure
    # Every column of the overlay's tables that names an account, a contact, a
    # conversation or a Shopify order, with what the database does to the row
    # when the record it names is destroyed:
    #   :cascade   the row goes with it (a foreign key ON DELETE CASCADE);
    #   :nullify   the column is emptied (ON DELETE SET NULL);
    #   :restrict  the record cannot be destroyed while the row is there (a
    #              foreign key without an action): an erasure removes the row first;
    #   :none      no foreign key: the row stays and names something that may
    #              be gone (a Shopify order is never a row of this database).
    # A table added to the overlay with such a column must be listed here, with
    # a decision about how an erasure reaches it; the spec of this list fails
    # until it is (custom/spec/lib/inclamo/erasure/references_spec.rb).
    module References
      COLUMN = /\A(?:(?:account|contact|contact_inbox|conversation|order|customer)_id|order_number|order_ids)\z/

      LIST = {
        'inclamo_ai_connections' => { 'account_id' => :cascade },
        'inclamo_ai_identity_verifications' => { 'account_id' => :restrict, 'contact_inbox_id' => :restrict, 'customer_id' => :none },
        'inclamo_ai_policies' => { 'account_id' => :restrict },
        'inclamo_ai_proposals' => { 'account_id' => :restrict, 'conversation_id' => :restrict },
        'inclamo_call_conversations' => { 'account_id' => :cascade, 'conversation_id' => :cascade, 'contact_id' => :none },
        # The tickets' contact is never a shopper (Erasure::Ticket).
        'inclamo_data_request_inboxes' => { 'account_id' => :cascade, 'contact_id' => :nullify },
        'inclamo_discount_presets' => { 'account_id' => :cascade },
        # The erasures' own record: it outlives what it names (KEPT).
        'inclamo_erasure_requests' => { 'account_id' => :none, 'conversation_id' => :none, 'order_ids' => :none },
        # Whom the account invited, by their address: it goes with the account.
        'inclamo_invitations' => { 'account_id' => :cascade },
        # A shop on a marketplace with its key; what is read of it goes with it
        # (connection_id, ON DELETE CASCADE).
        'inclamo_marketplace_connections' => { 'account_id' => :cascade },
        # A dialog there keeps its place without its conversation, so that it is
        # not filed again. The keys of its messages hold the platform's ids only.
        'inclamo_marketplace_threads' => { 'conversation_id' => :nullify },
        # What the team set up for comments and bound to its own posts:
        # nothing of a shopper's.
        'inclamo_meta_comment_sources' => { 'account_id' => :cascade },
        # Comments under those posts go with the account. Their authors are
        # known by Meta's ids only, never by an email, a phone or a customer of
        # the store, so a request about one shopper cannot name them. One of
        # their own is carried out by Erasure::Commenter.
        'inclamo_meta_comment_threads' => { 'account_id' => :cascade },
        'inclamo_meta_post_bindings' => { 'account_id' => :cascade },
        'inclamo_order_actions' => {
          'account_id' => :cascade, 'conversation_id' => :nullify, 'order_id' => :none, 'order_number' => :none, 'customer_id' => :none
        },
        'inclamo_preset_installs' => { 'account_id' => :cascade },
        # The store's row names no account from the start of its erasure on.
        'inclamo_provisioned_accounts' => { 'account_id' => :cascade },
        # The record of the store app's attempts keeps the attempt, not the account.
        'inclamo_provisioning_events' => { 'account_id' => :nullify },
        'inclamo_setup_states' => { 'account_id' => :restrict },
        'inclamo_shopify_connections' => { 'account_id' => :cascade },
        # The help center of a website's account, and which article was made of
        # which page of its site: nothing of a shopper's, and no text.
        'inclamo_site_articles' => { 'account_id' => :cascade },
        'inclamo_site_moves' => { 'account_id' => :cascade },
        'inclamo_sla_policies' => { 'account_id' => :cascade },
        'inclamo_sla_timers' => { 'conversation_id' => :cascade },
        'inclamo_support_central_requests' => { 'conversation_id' => :cascade },
        'inclamo_support_requests' => { 'account_id' => :cascade },
        'inclamo_team_queues' => { 'account_id' => :cascade },
        # A TikTok Shop's tokens go with the account; its products go with it
        # (connection_id, ON DELETE CASCADE), and its message keys hold TikTok's
        # ids only.
        'inclamo_tiktok_shop_connections' => { 'account_id' => :cascade },
        # What the store app was told of a website's account: it outlives the
        # account, to tell the app that it is gone (KEPT).
        'inclamo_website_account_notices' => { 'account_id' => :none },
        # How a website's account was made: it goes with the account.
        'inclamo_website_accounts' => { 'account_id' => :cascade },
        'inclamo_website_widgets' => { 'account_id' => :cascade },
        'inclamo_workspace_defaults' => { 'account_id' => :cascade }
      }.freeze

      # Tables that keep naming what was erased, by design: the erasures' own
      # record, and what the store app is still to be told, which goes when the
      # app confirmed the erasure (docs/app-website-account.md).
      KEPT = %w[inclamo_erasure_requests inclamo_website_account_notices].freeze

      # Tables of Chatwoot with an account's rows that nothing of Chatwoot's
      # removes with the account: its reports' daily totals, written for an
      # account with a reporting time zone.
      CHATWOOT_UNREACHED = %w[reporting_events_rollups].freeze

      module_function

      # [table, column] of the overlay's tables, as the database has them.
      def found
        connection.select_rows(<<~SQL.squish).select { |_table, column| COLUMN.match?(column) }
          SELECT columns.table_name, columns.column_name FROM information_schema.columns
          JOIN information_schema.tables ON tables.table_schema = columns.table_schema AND tables.table_name = columns.table_name
          WHERE columns.table_schema = current_schema() AND tables.table_type = 'BASE TABLE' AND columns.table_name LIKE 'inclamo\\_%'
        SQL
      end

      # Columns the database has and the list does not, and the other way round.
      def unlisted
        found - listed
      end

      def stale
        listed - found
      end

      def listed
        LIST.flat_map { |table, columns| columns.keys.map { |column| [table, column] } }
      end

      # [table, column, listed, actual] where the list says another thing than
      # the database's foreign key does.
      def mismatched
        LIST.flat_map do |table, columns|
          keys = connection.table_exists?(table) ? connection.foreign_keys(table) : []
          columns.filter_map do |column, listed|
            key = keys.find { |one| one.column == column }
            actual = key ? (key.on_delete || :restrict) : :none
            [table, column, listed, actual] unless actual == listed
          end
        end
      end

      # The overlay's tables whose rows hold back what `column` names, and so are
      # deleted before it: an account's by Erasure::Store, and by
      # Custom::DeleteObjectJob for every other way; one conversation's or one
      # inbox's by that job, one contact's by Custom::Concerns::Contact.
      def holding(column)
        LIST.select { |table, columns| columns[column] == :restrict && KEPT.exclude?(table) }.keys
      end

      def holding_account
        holding('account_id')
      end

      # Deletes the account's rows of these tables: of the ones that hold it
      # back, unless others are named.
      def delete_rows(account_id, tables = holding_account)
        tables.each { |table| delete_named(table, 'account_id', connection.quote(Integer(account_id))) }
      end

      # Deletes the rows that hold back `record`, or what Chatwoot destroys with
      # it: an account, an inbox, a contact or a conversation. Nothing holds back
      # anything else.
      def delete_rows_holding(record)
        case record
        when ::Account
          delete_rows(record.id)
        when ::Inbox, ::Contact
          delete_rows_of('conversation_id', record.conversations)
          delete_rows_of('contact_inbox_id', record.contact_inboxes)
        when ::Conversation
          delete_rows_of('conversation_id', ::Conversation.where(id: record.id))
        end
      end

      # Deletes the rows that hold back any of `records`, a relation of what
      # `column` names.
      def delete_rows_of(column, records)
        holding(column).each { |table| delete_named(table, column, records.select(:id).to_sql) }
      end

      # `ids` is SQL: a number, or a query of them.
      def delete_named(table, column, ids)
        connection.exec_delete("DELETE FROM #{connection.quote_table_name(table)} WHERE #{connection.quote_column_name(column)} IN (#{ids})")
      end
      private_class_method :delete_named

      def connection
        ActiveRecord::Base.connection
      end
    end
  end
end
