# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # A key as an administrator entered it in the form of its platform, with
    # the day it ends (capability marketplace-connection). `check!` looks at the
    # form, then asks the platform: a real reading call, before anything is
    # saved.
    class EnteredKey
      DAY = /\A\d{4}-\d{2}-\d{2}\z/

      # credentials: a Hash of the form's fields; what the form does not ask for
      # is left out. expires_on: "YYYY-MM-DD", or nothing.
      def initialize(platform:, credentials:, expires_on: nil)
        @platform = platform
        @adapter = Marketplaces.adapter_class(platform)
        @entered = Marketplaces.tidy_credentials(credentials).to_h.slice(*key_fields.map(&:name))
        @expires_on = expires_on.to_s.strip
      end

      # Whether the form had no key at all.
      def empty?
        @entered.empty?
      end

      # Whether the platform's form asks for the day the key ends.
      def dated?
        day_field.present?
      end

      # The day the key ends as a Date, or nil.
      def expires_on
        return unless dated?
        raise missing(day_field) if @expires_on.empty? ? day_field.required : !@expires_on.match?(DAY)
        return if @expires_on.empty?

        Date.iso8601(@expires_on).tap { |day| raise Refusal.new(:day_impossible, field: day_field.name) unless possible?(day) }
      rescue Date::Error
        raise missing(day_field)
      end

      # Whose key it is, as far as the platform tells: an Identity.
      def check!
        raise Refusal, :encryption_missing unless Chatwoot.encryption_configured?

        look_at_form!
        candidate = Inclamo::MarketplaceConnection.new(platform: @platform, credentials: @entered)
        Marketplaces.adapter(candidate, purpose: :check).check
      rescue Error => e
        report(e)
        raise refusal(e), cause: nil
      end

      # What a connection keeps of the key. An end the platform itself told is
      # better than the one that was typed.
      def attributes(identity)
        ends = identity.expires_at ? { credential_expires_at: identity.expires_at } : { credential_expires_on: expires_on }
        { credentials: @entered, renewal_expires_at: nil }.merge(ends)
      end

      private

      def fields
        @adapter.credential_fields
      end

      def key_fields
        fields.reject { |field| field.kind == :date }
      end

      def day_field
        fields.find { |field| field.kind == :date }
      end

      def look_at_form!
        blank = key_fields.find { |field| field.required && @entered[field.name].blank? }
        raise missing(blank) if blank

        expires_on
      end

      def missing(field)
        Refusal.new(:field_missing, field: field.name)
      end

      # Where the platform says how long a key lives: from tomorrow on, and no
      # further than one made today would reach.
      def possible?(day)
        return true unless @adapter.key_days

        today = Time.current.in_time_zone(@adapter.time_zone).to_date
        day.between?(today + 1, today + @adapter.key_days)
      end

      # A platform that refused the call for another reason, or whose answer
      # cannot be read, gave no answer about the key.
      def refusal(error)
        case error
        when Error::Unauthorized then Refusal.new(:key_refused)
        when Error::Forbidden then Refusal.new(:right_missing, right: error.right)
        else Refusal.new(:no_answer)
        end
      end

      # The message of an Error names neither the key nor what was answered.
      def report(error)
        Rails.logger.warn("[inclamo] a key of #{@platform} was not taken: #{error.class}: #{error.message}")
      end
    end
  end
end
