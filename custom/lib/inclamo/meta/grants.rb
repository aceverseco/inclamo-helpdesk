# frozen_string_literal: true

module Inclamo
  module Meta
    # What Meta lets the helpdesk do with a Page's token at one moment, as Meta
    # itself said it (GrantsReader): a token that has not run out may have lost
    # any of its permissions, or have been given them for other Pages only.
    class Grants
      OK = 'ok'
      # Given for businesses, whose ids say nothing of a Page.
      OF_BUSINESSES = 'business_management'
      OF_INSTAGRAM = 'instagram_'

      # `ok`, `reconnect` when Meta does not take the token for the Page, or
      # `rate_limited` or `unavailable` when Meta did not say.
      attr_reader :status

      # `scopes`: the permissions; `targets`: { permission => ids } of those
      # given for some Pages or Instagram accounts only; `data_access_until`:
      # when the access to Instagram's data ends, in seconds, 0 for never.
      def initialize(status:, scopes: [], targets: {}, data_access_until: 0)
        @status = status
        @scopes = scopes
        @targets = targets
        @data_access_until = data_access_until
      end

      # From the `data` of Meta's answer about a token, as the token of this
      # Page: Chatwoot stores whatever token it is given for one, and another
      # Page's or a person's is no better than a dead one.
      def self.of(data, page_id)
        return new(status: Error::UNAVAILABLE) unless data.is_a?(Hash) && [true, false].include?(data['is_valid'])
        return new(status: Error::RECONNECT) unless data['is_valid'] && of_page?(data, page_id)

        new(status: OK, scopes: Array(data['scopes']), targets: targets_of(data['granular_scopes']),
            data_access_until: data['data_access_expires_at'].to_i)
      end

      def self.of_page?(data, page_id)
        [nil, 'PAGE'].include?(data['type']) && [nil, page_id].include?(data['profile_id']&.to_s)
      end

      # A permission given for everything names no targets.
      def self.targets_of(entries)
        Array.wrap(entries).grep(Hash).group_by { |entry| entry['scope'] }
             .transform_values { |same| same.pluck('target_ids') }
             .reject { |_scope, lists| lists.any?(&:nil?) }
             .transform_values { |lists| lists.flatten.map(&:to_s) }
      end
      private_class_method :of_page?, :targets_of

      def ok?
        status == OK
      end

      # Whether Meta said that the token is no good.
      def dead?
        status == Error::RECONNECT
      end

      # Whether Meta said anything at all.
      def known?
        ok? || dead?
      end

      # Whether the permission holds for a Page and its Instagram account:
      # `ids` are Meta's ids of the two, and Meta may name either.
      def holds?(permission, ids)
        return false unless ok? && @scopes.include?(permission)
        return false if permission.start_with?(OF_INSTAGRAM) && instagram_ended?

        targets = @targets[permission]
        targets.nil? || permission == OF_BUSINESSES || targets.intersect?(ids)
      end

      # Meta ends an app's access to a person's data 90 days after they last
      # used it, while the token lives on. A Page's own permissions stay.
      def instagram_ended?
        @data_access_until.positive? && @data_access_until <= Time.current.to_i
      end

      # What `new` takes.
      def to_h
        { status: status, scopes: @scopes, targets: @targets, data_access_until: @data_access_until }
      end
    end
  end
end
