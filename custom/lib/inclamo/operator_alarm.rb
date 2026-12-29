# frozen_string_literal: true

require 'net/http'

module Inclamo
  # One line for the operator's chat, at the webhook the host's scripts post to
  # as well (ALERT_WEBHOOK_URL; deploy/lib.sh, `alarm`), for what the operator
  # should know today and no page shows. `reason` is a short code: a line with
  # the same one is posted once in `every`.
  #
  # Each call leaves one error line in the log, with what became of the post,
  # so an installation without a webhook has the alarm there. `text` therefore
  # holds nothing personal and no secret; the webhook's address is one, and is
  # in no line. The caller is never failed and waits TIME_LIMIT seconds at the
  # most.
  class OperatorAlarm
    WEBHOOK = 'ALERT_WEBHOOK_URL'
    KEY = 'INCLAMO_OPERATOR_ALARM::%<reason>s'
    TIME_LIMIT = 5
    MAX_TEXT = 1500

    # True when the line was posted now.
    def self.raise_once(reason, text, every: 1.day)
      new(reason, text, every).call
    end

    # `every` for a line that is due once in a day (UTC): what is left of it.
    def self.rest_of_the_day
      now = Time.now.utc
      (now.end_of_day - now).ceil.clamp(1, 1.day.to_i)
    end

    def initialize(reason, text, every)
      @key = format(KEY, reason: reason)
      @reason = reason
      @text = text.to_s.first(MAX_TEXT)
      @every = every
    end

    def call
      outcome = deliver
      Rails.logger.error("[inclamo alarm] #{@reason}: #{@text} (#{outcome})")
      outcome == :posted
    end

    private

    # Whoever sets the key posts. It is given back when the post failed, so the
    # next call tries again.
    def deliver
      return :no_webhook if webhook.blank?
      return :posted_before unless ::Redis::Alfred.set(@key, Time.current.to_i, nx: true, ex: @every.to_i)

      posted = post
      ::Redis::Alfred.delete(@key) unless posted
      posted ? :posted : :not_posted
    rescue StandardError
      # Redis itself: without it nobody knows whether the line was posted.
      :not_posted
    end

    def webhook
      ENV.fetch(WEBHOOK, '').strip
    end

    # The post the host's scripts make: `{"text": "..."}`. The address may hold
    # a token, so the request goes past whatever records HTTP calls.
    def post
      uri = URI.parse(webhook)
      request = Net::HTTP::Post.new(uri.request_uri, 'Content-Type' => 'application/json')
      request.body = { text: @text }.to_json
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = http.read_timeout = http.write_timeout = TIME_LIMIT
      answer = Timeout.timeout(TIME_LIMIT) { http.start { |connection| Uninstrumented.request(connection, request) } }
      answer.is_a?(Net::HTTPSuccess)
    rescue StandardError
      false
    end
  end
end
