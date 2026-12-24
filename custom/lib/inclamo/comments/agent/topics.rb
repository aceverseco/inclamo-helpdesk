# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # Whether the store switched a comment's topic off for its agent (capability
      # social-comments). The helpdesk keeps no copy of the topics: they are the
      # chat agent's personas, which the AI service holds and the "AI agent" page
      # switches (docs/ai-connector.md §1.6). A category belongs to the personas
      # named here; it is off when the agent has one of them and none is on.
      #
      # Asked at most once a minute. An AI service that does not answer, or has no
      # personas, switches nothing off: the category's mode still holds.
      module Topics
        PERSONAS = {
          'order_question' => %w[orders order_status], 'wants_to_buy' => %w[products product], 'product_question' => %w[products product]
        }.freeze
        KEPT_FOR = 1.minute
        TIME_LIMIT = 3

        module_function

        def off?(account_id, category)
          slugs = PERSONAS[category]
          return false unless slugs

          states = states_of(account_id).slice(*slugs).values
          states.present? && states.none?
        end

        # { slug => on } of the chat agent.
        def states_of(account_id)
          Rails.cache.fetch("inclamo:comments:topics:#{account_id}", expires_in: KEPT_FOR) { read(account_id) }
        end

        def read(account_id)
          connection = Inclamo::AiConnection.active_for(account_id)
          token = connection&.agent_bot&.access_token&.token
          return {} if token.blank? || connection.connection_id.blank?

          agents = Ai::ServiceClient.new.personas(service_url: connection.service_url, connection_id: connection.connection_id, token: token,
                                                  time_limit: TIME_LIMIT)
          agents.select { |agent| agent['channel'] == 'chat' }.flat_map { |agent| agent['personas'] }.to_h { |persona| persona.values_at('slug', 'enabled') }
        rescue Ai::Error => e
          Rails.logger.info("[inclamo comments] the agent's topics of account #{account_id} could not be read: #{e.class.name}")
          {}
        end
        private_class_method :states_of, :read
      end
    end
  end
end
