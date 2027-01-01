# frozen_string_literal: true

# The AI service says that it can take no voice calls of the account's websites
# for now, or that it can again (docs/ai-connector.md §5.9), so that no widget
# offers a call nobody can answer. What it said is kept on the connection
# (Inclamo::Ai::VoiceState).
#
# Only the agent bot of the account's connection may call it, with its token.
# Chatwoot's list of what a bot may call does not name this endpoint; the check
# below replaces it. A refused message changes nothing and leaves a line in the
# log, also when one of Chatwoot's own checks refuses it.
class Api::V1::Accounts::Inclamo::AiVoiceController < Api::V1::Accounts::BaseController
  skip_before_action :validate_bot_access_token!
  before_action :require_connected_bot
  # A body that is no JSON at all, read by the first check that asks for a parameter.
  rescue_from(ActionDispatch::Http::Parameters::ParseError) { refuse(:invalid_voice_state, :unprocessable_entity) }

  def update
    state = said
    return refuse(:invalid_voice_state, :unprocessable_entity) unless state

    ::Inclamo::Ai::VoiceState.tell(Current.account, @resource, state)
    render json: state.to_h
  rescue ::Inclamo::Ai::Error::NotConnected
    refuse(:not_connected, :conflict)
  end

  private

  # A reason may be any text, and only a short code of it is logged: the
  # request log does not show it.
  def process_action(*)
    hidden = request.get_header('action_dispatch.parameter_filter')
    request.set_header('action_dispatch.parameter_filter', [*hidden, /\Areason\z/])
    super
    log_refusal if response.status >= 400
  end

  # A token that is no agent bot's is unauthorised, as is the token of a bot
  # other than the connection's. A bot of an account whose AI agent is not
  # connected gets `not_connected`.
  def require_connected_bot
    bot = @resource if authenticate_by_access_token? && @resource.is_a?(AgentBot)
    return refuse(:unauthorized, :unauthorized) unless bot

    connection = ::Inclamo::AiConnection.active_for(Current.account.id)
    return refuse(:not_connected, :conflict) unless connection

    refuse(:unauthorized, :unauthorized) unless connection.agent_bot?(bot)
  end

  # The state the message names, or nil when it does not read.
  def said
    ::Inclamo::Ai::VoiceState.read(request.request_parameters)
  rescue ActionDispatch::Http::Parameters::ParseError
    nil
  end

  def refuse(code, http_status)
    @refusal = code
    render json: { error: code, message: I18n.t("inclamo.ai_voice.errors.#{code}") }, status: http_status
  end

  # The account as the address names it: a refused message may be about one
  # that is not there.
  def log_refusal
    account_id = request.path_parameters[:account_id].to_s[/\A\d{1,19}\z/] || '-'
    answer = [response.status, @refusal].compact.join(' ')
    Rails.logger.info("[inclamo] voice message for account #{account_id} refused with #{answer}: #{said || 'it does not read'}")
  end
end
