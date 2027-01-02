# frozen_string_literal: true

module Inclamo
  module Provisioning
    # Decides whether a request to a provisioning address comes from the store
    # app: one of the store app's addresses (Provisioning::ADDRESSES under a
    # store, Provisioning::ACCOUNT_ADDRESSES under an account of a website), a
    # signature made with the shared secret, a time within five minutes of ours
    # and a request id that reads as a UUID. Nothing says which of the checks
    # failed. Whether the request id was already used for another request is the
    # controller's question, asked after this one passed.
    #
    # The verdict is kept in the Rack environment: the request limits (which
    # count only requests that pass) and the controller read the same one.
    module Gate
      ENV_KEY = 'inclamo.provisioning.verdict'
      STORE = %r{\A/inclamo/provisioning/stores/(?<domain>[^/]+)(?<address>(?:/[^/]+){1,2})?\z}
      ACCOUNT = %r{\A/inclamo/provisioning/accounts/(?<id>[1-9]\d{0,9})(?<address>/[^/]+)\z}
      UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
      MAX_BODY = 64 * 1024
      # The pages of a site are texts, up to 50 of them.
      MAX_PAGES_BODY = 512 * 1024

      # `count` is the hourly count the request joins (see
      # Provisioning::ADDRESSES), nil for one that is not limited. Of
      # `shop_domain` and `account_id` the address names one.
      Verdict = Struct.new(:passed, :shop_domain, :account_id, :request_id, :digest, :count, keyword_init: true) do
        def passed?
          passed == true
        end

        # What the record of the attempt holds of it (ProvisioningEvent): an
        # account only while it is there.
        def record
          { shop_domain: shop_domain, request_id: request_id, account_id: (Account.where(id: account_id).pick(:id) if account_id) }
        end
      end

      module_function

      def check(env)
        env[ENV_KEY] ||= verdict(ActionDispatch::Request.new(env))
      end

      def verdict(request)
        named, methods, max_body = address(request.path)
        sent_id = request.get_header('HTTP_X_INCLAMO_REQUEST_ID').to_s
        named = { request_id: sent_id.downcase, **named }
        refused = Verdict.new(passed: false, **named)
        return refused unless methods && request.content_length.to_i <= max_body

        parts = { method: request.request_method, path: request.path, body: request.raw_post.to_s }
        return refused unless signed?(request, sent_id, parts) && UUID.match?(sent_id)

        Verdict.new(passed: true, **named, digest: RequestStore.digest(**parts), count: methods[request.request_method])
      end

      # Whom the address names, its methods with their counts (nil when it is
      # none of the app's) and the longest body it takes.
      def address(path)
        if (match = STORE.match(path))
          [{ shop_domain: match[:domain].downcase }, Provisioning::ADDRESSES[match[:address].to_s], MAX_BODY]
        elsif (match = ACCOUNT.match(path))
          [{ account_id: match[:id].to_i }, Provisioning::ACCOUNT_ADDRESSES[match[:address]],
           match[:address] == '/site-pages' ? MAX_PAGES_BODY : MAX_BODY]
        else
          [{}, nil, MAX_BODY]
        end
      end

      def signed?(request, request_id, parts)
        timestamp = request.get_header('HTTP_X_INCLAMO_TIMESTAMP').to_s
        secrets = Provisioning.secrets
        # Both checks always run, so a refusal takes the same time for either.
        matched = Signature.match?(secrets, request.get_header('HTTP_X_INCLAMO_SIGNATURE'), timestamp: timestamp,
                                                                                              request_id: request_id, **parts)
        fresh = Signature.fresh?(timestamp)
        secrets.any? && matched && fresh
      end
    end
  end
end
