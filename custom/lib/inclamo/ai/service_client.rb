# frozen_string_literal: true

module Inclamo
  module Ai
    # The calls the helpdesk makes to the AI service: registering a
    # connection, removing it (design D3, D4; docs/ai-connector.md §1),
    # changing its inboxes (capability agent-inbox-selection, §1.4), asking
    # for a voice session for a website visitor (§1.5), reading and
    # switching the merchant's personas (capability agent-personas, §1.6) and
    # asking about shoppers' comments (capability meta-comment-agent, §1.7).
    #
    # All go through Chatwoot's SSRF filter the way SafeFetch sends a webhook
    # (lib/safe_fetch/fetcher.rb): private and internal addresses are refused
    # unless SAFE_FETCH_ALLOW_PRIVATE_NETWORK is on. SafeFetch.fetch itself is
    # not used: it drops the body of an answer that is not 2xx, and a refusal's
    # body carries the message for the administrator. Redirects are not followed.
    class ServiceClient
      Registration = Data.define(:connection_id, :webhook_url)
      VoiceSession = Data.define(:server_url, :participant_token, :room)
      MAX_MESSAGE = 500
      MAX_URL = 2000
      MAX_SESSION_TOKEN = 8192
      MAX_ROOM = 200
      # A 429 without a usable time to wait; and the longest wait passed on.
      RETRY_AFTER = 60
      MAX_RETRY_AFTER = 3600
      # The answers of an AI service that has no such call.
      UNKNOWN_CALL = [404, 405, 501].freeze
      # A persona's slug, as the AI service writes it; the longest agent id
      # and persona text read, and how many agents and personas are kept.
      PERSONA_SLUG = /\A[a-z][a-z0-9_]{0,63}\z/
      MAX_AGENT_ID = 128
      MAX_PERSONA_TEXT = 500
      MAX_AGENTS = 20
      MAX_PERSONAS = 50
      CHANNELS = %w[chat voice].freeze

      # How host names are resolved; replaced in specs.
      def self.resolver
        SsrfFilter::DEFAULT_RESOLVER
      end

      # POST {service_url}/connections with the one-time token of the code.
      def register(code, body)
        response = request(:post, code.connections_url, token: code.token, body: body.to_json)
        status = response.code.to_i
        return registration_from(response) if status == 201
        raise refusal_from(response) if (400..499).cover?(status)

        raise Error::NotAnswered, "the AI service answered #{status}"
      end

      # DELETE {service_url}/connections/{id} with the bot's former token,
      # waiting at most `time_limit` seconds.
      def remove(service_url:, connection_id:, token:, time_limit: TIME_LIMIT)
        status = request(:delete, connection_url(service_url, connection_id), token: token, time_limit: time_limit).code.to_i
        raise Error::NotAnswered, "the AI service answered #{status}" unless (200..299).cover?(status)

        true
      end

      # PUT {service_url}/connections/{id}/inboxes with the bot's token and the
      # whole list of inboxes after the change. Any 2xx is accepted and its
      # body is not read; 404, 405 and 501 say the AI service has no such call;
      # another 4xx is a refusal with the AI service's message; anything else,
      # or nothing in time, is no answer.
      def change_inboxes(service_url:, connection_id:, token:, inbox_ids:, time_limit: TIME_LIMIT)
        body = { contract: CONTRACT, inbox_ids: inbox_ids }.to_json
        response = request(:put, "#{connection_url(service_url, connection_id)}/inboxes", token: token, body: body, time_limit: time_limit)
        status = response.code.to_i
        return true if (200..299).cover?(status)
        raise Error::ChangeUnsupported, "the AI service answered #{status}" if UNKNOWN_CALL.include?(status)
        raise refusal_from(response, 'refused_change_without_message') if (400..499).cover?(status)

        raise Error::NotAnswered, "the AI service answered #{status}"
      end

      # POST {service_url}/connections/{id}/voice-sessions with the bot's token,
      # the inbox and the visitor (`ip`, and `time_zone` when known). A 201
      # with the session is the session; 429 is a cap with the seconds to
      # wait; 409 says that no call can be taken now, with the moment one can
      # when the AI service knows it; another 4xx says why there is none;
      # anything else, or nothing within `time_limit` seconds, is no answer.
      def voice_session(service_url:, connection_id:, token:, inbox_id:, visitor:, time_limit: TIME_LIMIT)
        body = { contract: CONTRACT, inbox_id: inbox_id, visitor: visitor }.to_json
        response = request(:post, "#{connection_url(service_url, connection_id)}/voice-sessions", token: token, body: body, time_limit: time_limit)
        status = response.code.to_i
        return voice_session_from(response) if status == 201
        raise Error::VoiceCapped.new('the AI service answered 429', retry_after: retry_after_from(response)) if status == 429
        # 501 is a refusal too: the AI service has no voice (UNKNOWN_CALL).
        raise Error::NotAnswered, "the AI service answered #{status}" unless (400..499).cover?(status) || UNKNOWN_CALL.include?(status)

        raise voice_failure(status, response)
      end

      # GET {service_url}/connections/{id}/personas with the bot's token: the
      # merchant's agents, each with its personas. A 200 without a list of
      # agents is no answer; an agent or a persona that does not read is left
      # out. Other answers as #change_personas.
      def personas(service_url:, connection_id:, token:, time_limit: TIME_LIMIT)
        response = request(:get, "#{connection_url(service_url, connection_id)}/personas", token: token, time_limit: time_limit)
        status = response.code.to_i
        return agents_from(response) if status == 200

        raise persona_failure(status, response)
      end

      # PUT {service_url}/connections/{id}/personas with the bot's token, the
      # agent and the personas whose state it sets: the agent as the change
      # leaves it. 404, 405 and 501 say the AI service has no such call;
      # another 4xx is a refusal with the AI service's message; anything else,
      # or nothing in time, is no answer.
      def change_personas(service_url:, connection_id:, token:, agent_id:, enabled:, time_limit: TIME_LIMIT)
        body = { contract: CONTRACT, agent_id: agent_id, enabled: enabled }.to_json
        response = request(:put, "#{connection_url(service_url, connection_id)}/personas", token: token, body: body, time_limit: time_limit)
        status = response.code.to_i
        if status == 200
          agent = agent_from(parse(response))
          return agent if agent

          raise Error::NotAnswered, 'the AI service answered 200 without the agent'
        end
        raise persona_failure(status, response)
      end

      # POST {service_url}/connections/{id}/comment-turns with the bot's token
      # and the turn (Inclamo::Meta::TurnPayload). 202 says that the AI service
      # has it and will answer with the call of §5.6; 404, 405 and 501 say it has
      # no such call; another 4xx is a refusal; anything else, or nothing in
      # time, is no answer.
      def comment_turn(service_url:, connection_id:, token:, turn:, time_limit: TIME_LIMIT)
        body = { contract: CONTRACT, **turn }.to_json
        response = request(:post, "#{connection_url(service_url, connection_id)}/comment-turns", token: token, body: body, time_limit: time_limit)
        status = response.code.to_i
        return true if status == 202
        raise Error::CommentsUnsupported, "the AI service answered #{status}" if UNKNOWN_CALL.include?(status)
        raise refusal_from(response) if (400..499).cover?(status) && status != 429

        raise Error::NotAnswered, "the AI service answered #{status}"
      end

      private

      def persona_failure(status, response)
        return Error::PersonasUnsupported.new("the AI service answered #{status}") if UNKNOWN_CALL.include?(status)
        return refusal_from(response, 'refused_personas_without_message') if (400..499).cover?(status)

        Error::NotAnswered.new("the AI service answered #{status}")
      end

      def agents_from(response)
        agents = parse(response)['agents']
        raise Error::NotAnswered, 'the AI service answered 200 without agents' unless agents.is_a?(Array)

        agents.first(MAX_AGENTS).filter_map { |agent| agent_from(agent) }
      end

      # An agent as the helpdesk passes it on: its id, opaque, its channel and
      # its personas; nil when it does not read.
      def agent_from(value)
        return unless value.is_a?(Hash)

        agent_id, channel, personas = value.values_at('agent_id', 'channel', 'personas')
        return unless text?(agent_id, MAX_AGENT_ID) && CHANNELS.include?(channel) && personas.is_a?(Array)

        { 'agent_id' => agent_id, 'channel' => channel, 'personas' => personas.first(MAX_PERSONAS).filter_map { |persona| persona_from(persona) } }
      end

      # A persona without a name is shown by its slug, one without a
      # description with none.
      def persona_from(value)
        return unless value.is_a?(Hash) && value['slug'].is_a?(String) && value['slug'].match?(PERSONA_SLUG)

        flags = value.values_at('enabled', 'starts', 'switchable')
        return unless flags.all? { |flag| [true, false].include?(flag) }

        name = value['name'].is_a?(String) && value['name'].strip.present? ? value['name'].strip.first(MAX_PERSONA_TEXT) : value['slug']
        description = value['description'].is_a?(String) ? value['description'].strip.first(MAX_PERSONA_TEXT) : ''
        { 'slug' => value['slug'], 'name' => name, 'description' => description, 'enabled' => flags[0], 'starts' => flags[1], 'switchable' => flags[2] }
      end

      def voice_session_from(response)
        data = parse(response)
        server_url, token, room = data.values_at('server_url', 'participant_token', 'room')
        valid = media_url?(server_url) && text?(token, MAX_SESSION_TOKEN) && text?(room, MAX_ROOM)
        raise Error::VoiceUnavailable.new('the AI service answered 201 without a session', reason: 'malformed') unless valid

        VoiceSession.new(server_url: server_url, participant_token: token, room: room)
      end

      # The media server: WSS, or WS where Chatwoot may reach private networks (a test stack).
      def media_url?(value)
        return false unless text?(value, MAX_URL)

        uri = URI.parse(value)
        uri.host.present? && (uri.scheme == 'wss' || (uri.scheme == 'ws' && Ai.private_network_allowed?))
      rescue URI::InvalidURIError
        false
      end

      def text?(value, limit)
        value.is_a?(String) && value.present? && value.length <= limit
      end

      # A 409 is about every press for now, any other refusal about this one.
      def voice_failure(status, response)
        message = "the AI service answered #{status}"
        reason = voice_refusal(status, response)
        return Error::VoiceUnavailable.new(message, reason: reason) unless status == 409

        Error::VoiceNotNow.new(message, reason: reason, available_at: VoiceState.time(parse(response)['available_at']))
      end

      def voice_refusal(status, response)
        return 'unsupported' if UNKNOWN_CALL.include?(status)
        return 'unauthorized' if status == 401

        error = parse(response)['error']
        error.is_a?(String) && error.match?(/\A[a-z0-9_]{1,50}\z/) ? error : "refused_#{status}"
      end

      def retry_after_from(response)
        [parse(response)['retry_after'], response['Retry-After']].each do |value|
          seconds = Integer(value.is_a?(Float) ? value.ceil : value, exception: false)
          return seconds.clamp(1, MAX_RETRY_AFTER) if seconds
        end
        RETRY_AFTER
      end

      def connection_url(service_url, connection_id)
        "#{service_url.to_s.chomp('/')}/connections/#{ERB::Util.url_encode(connection_id.to_s)}"
      end

      def request(method, url, token:, body: nil, time_limit: TIME_LIMIT)
        headers = { 'Authorization' => "Bearer #{token}", 'Accept' => 'application/json' }
        headers['Content-Type'] = 'application/json' if body
        options = SafeFetch::RequestOptions.new(
          url: url, method: method, body: body, headers: headers, resolver: self.class.resolver,
          open_timeout: time_limit, read_timeout: time_limit, validate_content_type: false
        )
        Timeout.timeout(time_limit) { transport(options) }
      rescue Error
        raise
      rescue StandardError, Timeout::Error => e
        # The class only: a message may name the address or echo the request.
        raise Error::NotAnswered, "the AI service did not answer: #{e.class}"
      end

      def transport(options)
        return SafeFetch::PrivateNetworkRequest.new(options).perform if Ai.private_network_allowed?

        SsrfFilter.public_send(options.method, options.url, **options.request_options, max_redirects: 0, allow_unfollowed_redirects: true)
      end

      def registration_from(response)
        data = parse(response)
        connection_id = data['connection_id']
        webhook_url = data['webhook_url'].to_s
        valid_id = (connection_id.is_a?(String) && connection_id.present? && connection_id.length <= 200) || connection_id.is_a?(Integer)
        unless valid_id && webhook_url.length <= MAX_URL && Ai.acceptable_url?(webhook_url)
          raise Error::NotAnswered.new('the AI service answered 201 without a connection id and a webhook address', connection_id: valid_id ? connection_id.to_s : nil)
        end

        Registration.new(connection_id: connection_id.to_s, webhook_url: webhook_url)
      end

      def refusal_from(response, without_message = 'refused_without_message')
        data = parse(response)
        message = data['message'].is_a?(String) ? data['message'].strip.first(MAX_MESSAGE) : ''
        service_error = data['error'].is_a?(String) ? data['error'].first(100) : nil
        Error::Refused.new(message.presence || I18n.t("inclamo.ai_connection.errors.#{without_message}"), service_error: service_error)
      end

      def parse(response)
        data = JSON.parse(response.body.to_s)
        data.is_a?(Hash) ? data : {}
      rescue JSON::ParserError
        {}
      end
    end
  end
end
