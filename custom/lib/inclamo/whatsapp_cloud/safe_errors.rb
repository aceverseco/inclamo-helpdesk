# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Meta's refusals while a number is connected or its state is read, as
    # Chatwoot raises, logs, stores and shows them: Meta's sentence and code
    # without the rest of the answer, and without anything secret (SafeText).
    # Prepended in custom/config/overlay.rb.
    module SafeErrors
      # Stands in for the answer of a refused request.
      Refusal = Struct.new(:code, :parsed_response, :body, keyword_init: true) do
        def success?
          false
        end
      end

      def self.refusal(response, *secrets)
        error = details(response)
        message = SafeText.call(error['message'], also: secrets).presence
        body = [message || "HTTP #{response.code}", ("(code #{error['code'].to_i})" if error['code'])].compact.join(' ')
        safe = { 'message' => message, 'code' => error['code'], 'error_subcode' => error['error_subcode'] }.compact
        Refusal.new(code: response.code, parsed_response: { 'error' => safe }, body: body)
      end

      def self.details(response)
        answer = response.parsed_response
        error = answer['error'] if answer.is_a?(Hash)
        error.is_a?(Hash) ? error : {}
      rescue StandardError # an answer that says it is JSON and is not
        {}
      end
      private_class_method :details

      # ::Whatsapp::FacebookApiClient, which puts the whole body in its error.
      module GraphClient
        private

        def handle_response(response, error_message)
          super(response.success? ? response : SafeErrors.refusal(response, @access_token), error_message)
        end
      end

      # ::Whatsapp::HealthService
      module HealthReader
        private

        def handle_response(response)
          super(response.success? ? response : SafeErrors.refusal(response, *Secrets.values(@channel.provider_config)))
        end
      end

      # ::Whatsapp::Providers::WhatsappCloudService, when a number leaves
      # Embedded Signup for its own token.
      module ProviderCheck
        private

        def log_transfer_failure(check, response)
          super(check, SafeErrors.refusal(response, *Secrets.values(whatsapp_channel.provider_config)))
        end
      end

      # ::Whatsapp::CsatTemplateService, which hands on the body of the refusal:
      # it is logged, and read as JSON again for the page of the survey, or shown
      # as it stands when it is none.
      module SurveyTemplates
        def delete_template(template_name = nil)
          super.tap { |result| result[:response_body] = inclamo_safe_body(result[:response_body]) unless result[:success] }
        end

        private

        def process_template_creation_response(response, template_config = {})
          super(response.success? ? response : Refusal.new(code: response.code, body: inclamo_safe_body(response.body)), template_config)
        end

        def inclamo_safe_body(body)
          answer = JSON.parse(body.to_s)
          return '' unless answer.is_a?(Hash)

          safe = inclamo_safe(answer)
          safe == answer ? body : safe.to_json
        rescue JSON::ParserError
          ''
        end

        def inclamo_safe(part)
          case part
          when Hash then part.transform_values { |value| inclamo_safe(value) }
          when Array then part.map { |value| inclamo_safe(value) }
          when String then SafeText.call(part, @whatsapp_channel)
          else part
          end
        end
      end

      # ::Whatsapp::BusinessProfileService
      module ProfileReader
        private

        def log_error(response)
          super(SafeErrors.refusal(response, *Secrets.values(@channel.provider_config)))
        end
      end
    end
  end
end
