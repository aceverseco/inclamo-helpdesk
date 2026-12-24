# frozen_string_literal: true

module Inclamo
  module Meta
    # Asks Meta what Page tokens may do (Grants). Meta says it of any token of
    # an app to the app itself, so the app's own token does the asking.
    module GrantsReader
      TIME_LIMIT = 10 # seconds for all the Pages together
      AT_ONCE = 12
      KEPT_FOR = 60 # seconds
      # A failure that may pass is remembered for less, as PageReader does.
      UNAVAILABLE_KEPT_FOR = 15 # seconds

      # { channel id => Grants } of these Channel::FacebookPage, each read once.
      # `fresh` asks Meta even for what is remembered.
      def self.read(channels, fresh: false, deadline: Deadline.new(TIME_LIMIT))
        known = fresh ? {} : channels.to_h { |channel| [channel.id, recall(channel)] }.compact
        missing = channels.reject { |channel| known.key?(channel.id) }
        ask(missing.map { |channel| [channel.page_access_token, channel.page_id] }, deadline: deadline).zip(missing) do |grants, channel|
          remember(channel, grants)
          known[channel.id] = grants
        end
        known
      end

      # The Grants of these [token, id of its Page], in their order, all asked
      # for at the same time.
      def self.ask(tokens, deadline:)
        app_token = Meta.app_token
        return tokens.map { Grants.new(status: Error::UNAVAILABLE) } unless app_token

        client = Client.new
        # The threads only wait for Meta: the database and Redis stay with this one.
        tokens.each_slice(AT_ONCE).flat_map do |some|
          some.map { |token, page_id| Thread.new { ask_one(client, app_token, token, page_id, deadline) } }.map(&:value)
        end
      end

      def self.remember(channel, grants)
        ::Redis::Alfred.setex(memory_key(channel), grants.to_h.to_json, grants.status == Error::UNAVAILABLE ? UNAVAILABLE_KEPT_FOR : KEPT_FOR)
      end

      # A refusal of the question itself says nothing of the Page's token, not
      # even with the code of a dead one: a wrong secret of the app gives it too.
      def self.ask_one(client, app_token, token, page_id, deadline)
        Grants.of(client.object('debug_token', params: { input_token: token }, token: app_token, time_limit: deadline.left)['data'], page_id)
      rescue Error => e
        Rails.logger.warn("Inclamo: Meta did not say what the access of a Page allows. #{e.message}")
        Grants.new(status: e.status == Error::RATE_LIMITED ? Error::RATE_LIMITED : Error::UNAVAILABLE)
      end

      def self.recall(channel)
        kept = ::Redis::Alfred.get(memory_key(channel))
        Grants.new(**JSON.parse(kept).symbolize_keys) if kept
      end

      # Another token may do other things: its digest is part of the name.
      def self.memory_key(channel)
        "inclamo:meta:grants:#{channel.id}:#{Digest::SHA256.hexdigest(channel.page_access_token)}"
      end
      private_class_method :ask_one, :recall, :memory_key
    end
  end
end
