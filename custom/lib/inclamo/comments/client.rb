# frozen_string_literal: true

module Inclamo
  module Comments
    # Calls to Meta's Graph API for the comments of one connected account, with
    # the Page's token that Chatwoot's channel holds. FacebookClient,
    # InstagramClient and, for TikTok's own API, TiktokClient answer to the same
    # names, so a caller need not know the platform:
    #
    #   client = Inclamo::Comments::Client.for_account(comment_account)
    #   client.posts(after: nil)          # Remote::Page of Remote::Post
    #   client.post(id)                   # Remote::Post
    #   client.comments(post_id)          # Remote::Reading of Remote::Comment
    #   client.comment(id, post_id: nil)  # Remote::Comment; its post where the caller knows it
    #   client.reply(comment_id, text)    # the new comment's id
    #   client.private_message(comment_id, text) # Remote::PrivateMessage
    #   client.hide(id) / show(id) / like(id) / unlike(id) / delete(id) # true
    #
    # Each method is one request as Meta's reference describes it, except
    # #comments, which follows the pages. Nothing is retried: a reply that timed
    # out may have been published. The errors are Inclamo::Comments::Error's.
    #
    # The token travels in a header, as Meta::Client sends it, and every call
    # carries `appsecret_proof`, the HMAC-SHA256 of the token with the app's
    # secret: an app may be set to refuse calls without it.
    class Client
      DEFAULT_TIME_LIMIT = 10 # seconds
      # A post with more comments than this is read as far as here, newest
      # first, and the reading is not complete.
      MAX_PAGES = 20

      # Meta's error codes (Handle errors, Graph API; Error codes, Instagram
      # platform; Rate limits). 200-299 are missing permissions.
      TEMPORARY_CODES = [1, 2].freeze
      THROTTLED_CODES = [4, 17, 32, 341, 613, 80_001, 80_002, 80_006].freeze
      UNAUTHORIZED_CODES = [102, 190].freeze
      PERMISSION_CODES = [3, 10, *200..299].freeze
      BLOCKED_CODE = 368
      # "Unsupported request: object does not exist, or missing permissions".
      MISSING_OBJECT = [100, 33].freeze

      ID_FORMAT = /\A[A-Za-z0-9_-]{1,128}\z/

      class << self
        def for_account(comment_account, **)
          return TiktokClient.for_account(comment_account, **) if comment_account.platform == TIKTOK

          page = comment_account.page
          raise Error::NotConfigured, 'the account has no connected Page' unless page

          klass = comment_account.platform == INSTAGRAM ? InstagramClient : FacebookClient
          klass.new(account_id: comment_account.external_id, page_id: page.page_id, access_token: page.page_access_token, **)
        end
      end

      def initialize(account_id:, page_id:, access_token:, app_secret: Meta.app_secret, time_limit: DEFAULT_TIME_LIMIT)
        raise Error::NotConfigured, 'Meta is not configured on this installation' if app_secret.blank?
        # A token with a line break cannot travel in a header.
        raise Error::NotConfigured, 'the Page holds no access token' if access_token.blank? || access_token.match?(/[\r\n]/)

        @account_id = segment(account_id)
        @page_id = segment(page_id)
        @access_token = access_token
        @app_secret = app_secret
        @time_limit = time_limit
      end

      # Never prints the token.
      def inspect
        "#<#{self.class.name} account_id=#{@account_id.inspect}>"
      end

      # The one private reply to a comment (Private Replies, of the Messenger
      # platform and of Instagram's), sent by the Page on both platforms: an
      # Instagram account through the Page it is linked to. Text only, a link in it.
      def private_message(comment_external_id, text)
        sent = write(:post, "#{page_id}/messages", json: { recipient: { comment_id: segment(comment_external_id) }, message: { text: text } })
        Remote::PrivateMessage.new(message_id: sent['message_id'].presence, recipient_id: sent['recipient_id'].presence)
      end

      private

      attr_reader :account_id, :page_id

      def get(path, params = {})
        request(:get, path, query: params)
      end

      # A write answers an id or `success`; anything else is a refusal.
      def write(method, path, query: {}, form: nil, json: nil)
        answer = request(method, path, query: query, form: form, json: json)
        raise Error::Refused.new('Meta did not accept the action', reason: 'not accepted') if answer['success'] == false

        answer
      end

      def succeeded(answer)
        return true if answer['success'] == true

        raise Error::InvalidResponse, 'Meta answered without a result'
      end

      def created_id(answer)
        answer['id'].presence&.to_s || raise(Error::InvalidResponse, 'Meta answered without an id')
      end

      # A page of a list, each item turned by the block.
      def page_of(answer, &)
        items = answer['data']
        raise Error::InvalidResponse, 'Meta answered without a list' unless items.is_a?(Array)

        Remote::Page.new(items: items.filter_map(&), after: following(answer['paging']))
      end

      # The cursor of the next page: Meta leaves `next` out on the last one.
      def following(paging)
        paging.dig('cursors', 'after').presence if paging.is_a?(Hash) && paging['next'].present?
      end

      # Reads a list to its end or to `max_pages`. The first page's failure is
      # the caller's; a later one ends the reading with what was read.
      def read_all(max_pages)
        items = []
        after = nil
        max_pages.times do |number|
          page = yield(after)
          items.concat(page.items)
          after = page.after
          return Remote::Reading.new(comments: items, complete: true) if after.nil?
        rescue Error => e
          raise if number.zero?

          return Remote::Reading.new(comments: items, complete: false, error: e)
        end
        Remote::Reading.new(comments: items, complete: false)
      end

      def segment(id)
        value = id.to_s
        raise ArgumentError, 'invalid Meta id' unless value.match?(ID_FORMAT)

        value
      end

      def request(method, path, query: {}, form: nil, json: nil)
        uri = URI.parse("#{Meta.graph_url}/#{path}")
        uri.query = URI.encode_www_form(query.compact.merge(appsecret_proof: proof))
        body, type = form ? [URI.encode_www_form(form), 'application/x-www-form-urlencoded'] : [json&.to_json, 'application/json']
        headers = { 'authorization' => "Bearer #{@access_token}", 'content-type' => (type if body) }.compact
        response = Http.request(method, uri, headers: headers, body: body, time_limit: @time_limit)
        answer_of(response)
      end

      def proof
        OpenSSL::HMAC.hexdigest('SHA256', @app_secret, @access_token)
      end

      def answer_of(response)
        status = response.code.to_i
        answer = parsed(response.body)
        raise error_of(answer['error'], status) if answer.is_a?(Hash) && answer['error'].is_a?(Hash)
        raise Error::Unavailable.new("Meta answered HTTP #{status}", http_status: status) if status >= 500
        raise Error::Throttled.new('Meta takes no more requests now', http_status: status) if status == 429
        raise Error::InvalidResponse.new("Meta answered HTTP #{status} without a readable body", http_status: status) unless answer.is_a?(Hash)
        raise Error::Refused.new("Meta answered HTTP #{status}", http_status: status) unless status.between?(200, 299)

        answer
      end

      def parsed(body)
        JSON.parse(body.to_s)
      rescue JSON::ParserError
        nil
      end

      def error_of(error, status)
        code = error['code'].to_i
        subcode = error['error_subcode']&.to_i
        error_class(code, subcode, status, error['is_transient'] == true)
          .new("Meta error #{code}#{"/#{subcode}" if subcode}", code: code, subcode: subcode, http_status: status, trace_id: error['fbtrace_id'],
                                                                 reason: (reason_of(error) unless UNAUTHORIZED_CODES.include?(code)))
      end

      # Meta's words, for a person. Those about a refused token may quote it, so
      # they are left out above, and the token is taken out of any other.
      def reason_of(error)
        (error['error_user_msg'].presence || error['message']).to_s.gsub(@access_token, '[token]').presence
      end

      def error_class(code, subcode, status, temporary)
        return Error::Throttled if THROTTLED_CODES.include?(code) || status == 429
        return Error::Unauthorized if UNAUTHORIZED_CODES.include?(code)
        return Error::Blocked if code == BLOCKED_CODE
        return Error::Unavailable if TEMPORARY_CODES.include?(code) || temporary || status >= 500
        return Error::PermissionMissing if PERMISSION_CODES.include?(code)
        return Error::NotFound if [code, subcode] == MISSING_OBJECT || status == 404

        Error::Refused
      end
    end
  end
end
