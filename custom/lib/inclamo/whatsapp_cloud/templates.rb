# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The message templates of a number's business account at Meta: creates one,
    # deletes one, and reads the list again. What Meta answered goes at once
    # into the list Chatwoot keeps (`message_templates`), which the composer,
    # the settings and the check before sending read.
    class Templates
      # Why nothing was done: a code, and Meta's own words where it gave some.
      # `detail` is for the log.
      class Refused < StandardError
        attr_reader :code, :words

        def initialize(code, words: nil, detail: nil)
          super([code, detail, words].compact.join(', '))
          @code = code
          @words = words
        end
      end

      # Seconds for all the calls of one request: in production the web server
      # ends a request after 15.
      TIME_LIMIT = 12
      CALL_TIME_LIMIT = 10
      # Longer than a request can last, so that only a request that died leaves
      # its lock behind.
      LOCKED_FOR = 30.seconds
      # The address Chatwoot reads the list at, and proves the credentials with.
      LIST_VERSION = 'v14.0'

      # Templates in one page of the list. Meta's own pages are small, and an
      # account with hundreds of templates would not be read in time.
      PAGE_SIZE = 100

      # The same name in the same language, the only thing Meta tells apart here.
      TAKEN_SUBCODE = 2_388_024
      # Meta's own failures and its limits of calls, of the app and of a
      # business account: the same request may succeed later.
      BUSY_CODES = [1, 2, 4, 17, 613, 80_007, 80_008].freeze
      NO_ANSWER = [Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError, Net::HTTPBadResponse, Zlib::Error,
                   HTTParty::Error].freeze

      # A template of the list as the dashboard is told of it.
      def self.present(template)
        reason = template['rejected_reason']
        body = Array(template['components']).find { |part| part['type'] == 'BODY' }
        { **%w[id name language category status].index_with { |key| template[key] },
          'rejected_reason' => (reason unless reason == 'NONE'), 'body' => body && body['text'] }
      end

      def initialize(channel, time_limit: TIME_LIMIT)
        @channel = channel
        @deadline = ::Inclamo::Meta::Deadline.new(time_limit)
      end

      # Answers the new template, as the list now has it.
      def create(draft)
        alone(draft) do
          refuse!('duplicate_name') if stored.any? { |one| one.values_at('name', 'language') == [draft.name, draft.language] }

          template = made_of(draft, ask(:post, version, body: draft.payload.to_json))
          change_lists { |list| [*list.reject { |one| one['id'] == template['id'] }, template] }
          template
        end
      end

      # By its id too: by the name alone Meta deletes it in every language.
      def delete(id:, name:)
        refuse!('not_found') unless stored.any? { |one| one.values_at('id', 'name').map(&:to_s) == [id.to_s, name.to_s] }

        answer = ask(:delete, version, query: { hsm_id: id.to_s, name: name.to_s })
        refuse!('unavailable') unless answer['success']
        change_lists { |list| list.reject { |one| one['id'].to_s == id.to_s } }
      end

      # Reads the whole list. An empty one empties ours; when any page of it
      # fails, ours stays as it was.
      def refresh
        @channel.mark_message_templates_updated
        before = stored
        replace(before, with_reasons(read))
        stored
      end

      private

      def refuse!(code, **facts)
        raise Refused.new(code, **facts)
      end

      # A second click, or a colleague's, while Meta is still being asked.
      def alone(draft)
        made = nil
        key = "INCLAMO::WHATSAPP_TEMPLATE::#{business_account_id}::#{draft.language}::#{draft.name}"
        free = ::Redis::LockManager.new.with_lock(key, LOCKED_FOR) { made = yield }
        free ? made : refuse!('duplicate_name')
      end

      def made_of(draft, answer)
        refuse!('unavailable') if answer['id'].blank?

        given = answer.slice('id', 'status', 'category').compact_blank.transform_values(&:to_s)
        with_reasons([{ **draft.payload.deep_stringify_keys, 'parameter_format' => 'POSITIONAL', 'status' => 'PENDING', **given }]).first
      end

      def read(**query)
        list = []
        loop do
          answer = ask(:get, LIST_VERSION, query: { limit: PAGE_SIZE, **query })
          refuse!('unavailable') unless answer['data'].is_a?(Array)
          list.concat(answer['data'].grep(Hash))
          paging = answer['paging']
          after = paging.dig('cursors', 'after') if paging.is_a?(Hash) && paging['next'].present?
          return list if after.blank?

          query = { **query, after: after }
        end
      end

      # Meta gives the reason of a rejection only to those who ask for it by
      # name. Without it the list is still the list.
      def with_reasons(list)
        return list if list.none? { |one| one['status'] == 'REJECTED' }

        reasons = read(status: 'REJECTED', fields: 'id,rejected_reason').index_by { |one| one['id'] }
        list.map { |one| one.merge(reasons.fetch(one['id'], {}).slice('rejected_reason')) }
      rescue Refused
        list
      end

      def stored
        as_list(::Channel::Whatsapp.where(id: @channel.id).pick(:message_templates))
      end

      # Chatwoot's column holds {} until the first list.
      def as_list(value)
        value.is_a?(Array) ? value : []
      end

      # Whoever created or deleted a template while Meta was being read wrote a
      # newer list than the one just read.
      def replace(before, list)
        ::Channel::Whatsapp.transaction do
          next unless as_list(::Channel::Whatsapp.lock.where(id: @channel.id).pick(:message_templates)) == before

          # update_columns skips touch, so the dashboard's copy is dropped here.
          @channel.account.update_cache_key('inbox') if list != before
          write(@channel, list, message_templates_last_updated: Time.current)
        end
      end

      # In every inbox of the account whose number is of the same business
      # account: the templates are the business account's, not the number's.
      def change_lists
        ::Channel::Whatsapp.where(account_id: @channel.account_id, provider: 'whatsapp_cloud')
                           .where("provider_config->>'business_account_id' = ?", business_account_id).find_each do |channel|
          channel.with_lock { write(channel, yield(as_list(channel.message_templates))) }
        end
        @channel.account.update_cache_key('inbox')
      end

      # Past the validations: they ask Meta about the credentials.
      def write(channel, list, **facts)
        channel.update_columns(message_templates: list, **facts) # rubocop:disable Rails/SkipsModelValidations
      end

      def ask(verb, graph_version, query: nil, body: nil)
        address = "#{ENV.fetch('WHATSAPP_CLOUD_BASE_URL', 'https://graph.facebook.com')}/#{graph_version}/#{business_account_id}/message_templates"
        response = Timeout.timeout([@deadline.left, CALL_TIME_LIMIT].min) do
          HTTParty.public_send(verb, address, headers: headers, query: query.presence, body: body, format: :plain, follow_redirects: false,
                                              max_retries: 0)
        end
        answer = parse(response.body)
        response.success? && !answer.key?('error') ? answer : raise(refusal(response.code, answer['error']))
      rescue *NO_ANSWER, ::Inclamo::Meta::Error => e
        refuse!('unavailable', detail: e.class.name)
      end

      def headers
        token = @channel.template_access_token.to_s.strip
        # Net::HTTP sends no header with a line break in it.
        refuse!('refused_by_meta', detail: 'no usable token') if token.blank? || token.match?(/[\r\n]/)

        { 'Authorization' => "Bearer #{token}", 'Content-Type' => 'application/json' }
      end

      def parse(body)
        answer = JSON.parse(body.to_s.dup.force_encoding(Encoding::UTF_8).scrub)
        answer.is_a?(Hash) ? answer : {}
      rescue JSON::ParserError
        {}
      end

      def refusal(status, error)
        error = {} unless error.is_a?(Hash)
        detail = "HTTP #{status}, code #{error['code'].to_i}"
        return Refused.new('duplicate_name', detail: detail) if error['error_subcode'].to_i == TAKEN_SUBCODE
        return Refused.new('unavailable', detail: detail) if busy?(status, error)

        words = error.values_at('error_user_msg', 'message').find(&:present?)
        Refused.new('refused_by_meta', words: words && SafeText.call(words, @channel), detail: detail)
      end

      def busy?(status, error)
        status == 429 || status >= 500 || status.between?(300, 399) || error['is_transient'] == true || BUSY_CODES.include?(error['code'].to_i)
      end

      # The version the rest of the connection is made with.
      def version
        GlobalConfigService.load('WHATSAPP_API_VERSION', 'v22.0')
      end

      def business_account_id
        @channel.provider_config['business_account_id']
      end
    end
  end
end
