# frozen_string_literal: true

# The personas of the account's AI agents, for administrators only
# (capability agent-personas; docs/ai-connector.md §1.6): read from the AI
# service each time, and switched on and off there. The AI service holds them;
# the helpdesk keeps nothing of an answer. An AI service without the calls is
# no error: the read says `supported: false` and the page says the agent does
# not support personas. One that has the calls and not the connection is
# `not_connected`, as an account without a connection.
class Api::V1::Accounts::Inclamo::AiPersonasController < Api::V1::Accounts::BaseController
  before_action :require_administrator

  ERROR_STATUS = {
    forbidden: :forbidden,
    not_connected: :not_found,
    not_answered: :bad_gateway
  }.freeze
  # A change names at most this many personas.
  MAX_SWITCHES = 50

  def show
    render json: { supported: true, agents: client.personas(**connection) }
  rescue ::Inclamo::Ai::Error::PersonasUnsupported
    render json: { supported: false, agents: [] }
  rescue ::Inclamo::Ai::Error::Refused => e
    refused(e)
  rescue ::Inclamo::Ai::Error => e
    refuse(e.code)
  end

  # PUT { agent_id: "…", enabled: { "<slug>": true | false } }: the personas
  # whose state the change sets; the others keep theirs.
  def update
    change = requested_change
    agent = client.change_personas(**connection, **change)
    Rails.logger.info("[inclamo] the AI agent's personas of account #{Current.account.id} were switched by user #{Current.user.id}: " \
                      "#{change[:enabled].map { |slug, on| "#{slug} #{on ? 'on' : 'off'}" }.join(', ')}")
    render json: { supported: true, agent: agent }
  rescue ::Inclamo::Ai::Error::Refused => e
    refused(e)
  rescue ::Inclamo::Ai::Error => e
    refuse(e.code)
  end

  private

  def connection
    record = ::Inclamo::AiConnection.active_for(Current.account.id)
    token = record&.agent_bot&.access_token&.token
    raise ::Inclamo::Ai::Error::NotConnected, 'the account is not connected' unless token

    { service_url: record.service_url, connection_id: record.connection_id, token: token }
  end

  def requested_change
    agent_id = params[:agent_id]
    enabled = params[:enabled].respond_to?(:to_unsafe_h) ? params[:enabled].to_unsafe_h : nil
    valid = agent_id.is_a?(String) && agent_id.present? && agent_id.length <= ::Inclamo::Ai::ServiceClient::MAX_AGENT_ID &&
            enabled.present? && enabled.size <= MAX_SWITCHES &&
            enabled.all? { |slug, on| slug.to_s.match?(::Inclamo::Ai::ServiceClient::PERSONA_SLUG) && [true, false].include?(on) }
    raise ::Inclamo::Ai::Error::InvalidPersonas, 'the change names no agent or persona' unless valid

    { agent_id: agent_id, enabled: enabled.to_h { |slug, on| [slug.to_s, on] } }
  end

  def client
    ::Inclamo::Ai::ServiceClient.new
  end

  def require_administrator
    refuse(:forbidden) unless Current.account_user&.administrator?
  end

  def refused(error)
    render json: { error: 'refused', message: error.message, service_error: error.service_error }, status: :unprocessable_entity
  end

  def refuse(code)
    code = code.to_sym
    render json: { error: code, message: I18n.t("inclamo.ai_connection.errors.#{code}") }, status: ERROR_STATUS.fetch(code, :unprocessable_entity)
  end
end
