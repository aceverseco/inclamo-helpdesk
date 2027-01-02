# frozen_string_literal: true

module Inclamo
  module Provisioning
    # The store app's answer to a wish to move a site into articles
    # (docs/app-website-account.md, part 2), read and checked before anything is
    # looked up or written: the pages it read, or why it read none. A body that
    # does not read raises Payload::Invalid, and nothing of it is taken. What was
    # left out is the exception: an entry that does not read is passed over.
    class SitePagesPayload
      MAX_PAGES = 50
      MAX_REF = 1000
      MAX_LEFT_OUT = 100
      MAX_COUNT = 1_000_000
      HOST = WebsiteAccountNotices::SiteAddress::HOST
      ZONE = /(?:z|[+-]\d\d:?\d\d)\z/i
      LEFT_OUT = %w[too_long too_many no_text no_answer forbidden not_found].freeze
      REASONS = %w[moved refused forbidden not_found no_text too_long no_address no_answer].freeze

      Page = Struct.new(:ref, :title, :content, keyword_init: true)

      # `host` is the site's without www., nil only for an answer without an
      # address; `left_out` holds what is kept of each page: ref, title, reason.
      attr_reader :move_site, :host, :pages, :left_out, :left_out_count, :reason, :leads_to

      def initialize(raw_body)
        @body = parse(raw_body)
        invalid!("contract must be #{CONTRACT}", 'contract_unsupported') unless @body['contract'] == CONTRACT

        @move_site = read_moment
        @host = read_host
        @pages = []
        @left_out = []
        @left_out_count = 0
        case @body['outcome']
        when 'read' then read_pages
        when 'unreadable' then read_reason
        else invalid!('outcome is neither read nor unreadable')
        end
      end

      def read?
        @reason.nil?
      end

      private

      # A body that is not a JSON object states no contract version at all.
      def parse(raw_body)
        body = JSON.parse(raw_body.to_s)
        body.is_a?(Hash) ? body : invalid!('the body is not a JSON object', 'contract_unsupported')
      rescue JSON::ParserError
        invalid!('the body is not a JSON object', 'contract_unsupported')
      end

      def read_moment
        value = @body['move_site']
        invalid!('move_site is not a moment with a zone') unless value.is_a?(String) && ZONE.match?(value)

        Time.iso8601(value)
      rescue ArgumentError
        invalid!('move_site is not a moment with a zone')
      end

      def read_host
        return if @body['site_url'].nil? && @body['outcome'] == 'unreadable'

        origin = StorefrontAddress.origin(@body['site_url']) || invalid!('site_url is not an absolute HTTPS address')
        URI.parse(origin).host.delete_prefix('www.')
      end

      def read_pages
        pages = @body['pages']
        invalid!("pages is not a list of 1 to #{MAX_PAGES}") unless pages.is_a?(Array) && pages.size.between?(1, MAX_PAGES)

        @pages = pages.map.with_index { |page, index| page?(page) ? page_of(page) : invalid!("pages[#{index}] does not read") }
        invalid!('a ref stands twice in pages') if @pages.uniq(&:ref).size < @pages.size

        read_left_out
      end

      def page?(page)
        page.is_a?(Hash) && ref?(page['ref']) && text?(page['title'], Article::MAX_STRING_COLUMN_LENGTH) &&
          text?(page['content'], Article::MAX_TEXT_COLUMN_LENGTH)
      end

      def page_of(page)
        Page.new(ref: page['ref'], title: page['title'], content: page['content'])
      end

      def read_left_out
        entries = Array.wrap(@body['left_out']).select { |entry| left_out?(entry) }
        @left_out = entries.first(MAX_LEFT_OUT).map { |entry| entry.slice('ref', 'title', 'reason') }
        count = @body['left_out_count']
        @left_out_count = count.is_a?(Integer) ? count.clamp(entries.size, MAX_COUNT) : entries.size
      end

      def left_out?(entry)
        entry.is_a?(Hash) && ref?(entry['ref']) && LEFT_OUT.include?(entry['reason']) &&
          (entry['title'].nil? || text?(entry['title'], Article::MAX_STRING_COLUMN_LENGTH))
      end

      def read_reason
        @reason = @body['reason']
        invalid!('reason is none of the contract') unless REASONS.include?(@reason)
        return unless @reason == 'moved'

        @leads_to = @body['leads_to']
        invalid!('leads_to is not a host') unless text?(@leads_to, Article::MAX_STRING_COLUMN_LENGTH) && HOST.match?(@leads_to)
      end

      def ref?(value)
        text?(value, MAX_REF) && value.start_with?('/')
      end

      # What the database and an article take: some characters, no more than `max`,
      # and no NUL.
      def text?(value, max)
        value.is_a?(String) && value.valid_encoding? && value.exclude?("\0") && value.present? && value.length <= max
      end

      def invalid!(message, code = 'invalid_request')
        raise Payload::Invalid.new(code, message)
      end
    end
  end
end
