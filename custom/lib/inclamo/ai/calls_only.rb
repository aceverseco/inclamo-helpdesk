# frozen_string_literal: true

module Inclamo
  module Ai
    # The operator's door to the AI agent (docs/ai-connector.md §1.5), for an
    # account that neither door of Connect serves: no store for the store app
    # to connect, and no AI service that issues connection codes, as when the
    # account's own service only files finished calls
    # (docs/ai-connector-calls.md). Run from a shell on the installation:
    # `rake 'inclamo:ai:connect_calls_only[account_id,service_url]'`.
    #
    # It leaves what a connection without inboxes has: the agent bot, the
    # Phone inbox (the one of an earlier connection when it is still there),
    # the fixed labels and the attributes of a call. Nobody is asked anything.
    # The bot has no address, so Chatwoot sends it nothing
    # (app/listeners/agent_bot_listener.rb); the connection has no connection
    # id, so its inboxes cannot be changed (ChangeInboxes) and a
    # disconnection tells no AI service. `service_url` names the service that
    # files the calls, for the record only: the helpdesk never calls it.
    #
    # The bot's token is not given here: an administrator of the account
    # reads it in Settings → Bots.
    module CallsOnly
      VIA = 'operator'

      # A refusal, with the reason for the operator.
      class Refused < StandardError; end

      module_function

      def connect!(account_id, service_url)
        raise Refused, 'encryption is not configured on this installation' unless Chatwoot.encryption_configured?

        account = Account.find_by(id: Integer(account_id.to_s, 10, exception: false))
        raise Refused, "no account #{account_id.to_s.inspect}" unless account
        raise Refused, "account #{account.id} is suspended" unless account.active?
        raise Refused, 'the service address must be an absolute HTTPS address' unless Ai.acceptable_url?(service_url.to_s.strip)

        Ai.with_account_lock(account) { connect(account, service_url.to_s.strip.chomp('/')) }
      rescue Error::Busy
        raise Refused, "the connection of account #{account.id} is being changed; try again in a moment"
      end

      def connect(account, service_url)
        record = Inclamo::AiConnection.find_or_initialize_by(account_id: account.id)
        if record.persisted? && record.active?
          raise Refused, "account #{account.id} is already connected; its Phone inbox is #{record.phone_inbox_id}"
        end

        ActiveRecord::Base.transaction do
          bot = AgentBot.create!(account: account, name: I18n.t('inclamo.ai_connection.bot_name'),
                                 description: I18n.t('inclamo.ai_connection.calls_only_bot_description'))
          phone, _made = Connect.phone_inbox(account, record)
          Labels.ensure_fixed!(account)
          Calls::Attributes.define!(account)
          record.update!(
            service_url: service_url, connection_id: nil, agent_bot_id: bot.id, phone_inbox_id: phone.id, inbox_ids: [],
            state: 'connected', connected_by: nil, connected_via: VIA, connected_at: Time.current, disconnected_at: nil,
            removal_error: nil, inbox_change_error: nil, last_delivered_at: nil, last_failed_at: nil, last_error: nil, last_reply_at: nil
          )
        end
        record
      end
    end
  end
end
