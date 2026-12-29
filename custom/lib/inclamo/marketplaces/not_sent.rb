# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Why a reply, or a part of it, did not leave or arrive: a code, and what its
    # sentence names. The sentences are inclamo.marketplaces.replies.<code>, in
    # the account's language; a code nobody has worded gets the one of :other.
    #
    #   NotSent.new(:not_connected)
    #   NotSent.new(:closed, platform: adapter_class.title)
    #   NotSent.new(:blocked, platform: adapter_class.title, reason: 'Advertising')
    #   NotSent.new(:partly, sent: 1, total: 2, because: failure)
    #   NotSent.for(error, adapter_class)
    #
    # A `reason` that is a string is the platform's own words, a symbol a whole
    # sentence of ours. `because` is the NotSent of the part that failed, or of
    # what kept a reply from being looked for (:unknown); it is said first. Where
    # a part has arrived, or may have, a sentence that says that nothing was sent
    # has another in its place: replies.rest.<code>. A platform the common
    # sentence does not fit has its own: platforms.<its key>.replies.<code>.
    class NotSent < StandardError
      SCOPE = 'inclamo.marketplaces'
      # The most that is shown of a platform's words and of a file's name.
      WORDS = 300
      NAME = 80
      # The sentence in place of one that lacks a detail.
      WITHOUT = {
        no_right: [:right, :no_right_unnamed],
        role_without_right: [:right, :no_right_unnamed],
        refused: [:reason, :refused_silently],
        blocked: [:reason, :blocked_silently],
        address_blocked: [:ends_at, :slow_down],
        too_many_files: [:limit, :other],
        file_type: [:name, :file],
        file_too_large: [:name, :file],
        file: [:types, :files_not_taken]
      }.freeze
      # The rest cannot leave as it is, so sending again does not send it.
      ANEW = %i[file file_type file_too_large file_missing files_not_taken files_not_built text_only text_required file_without_text
                too_many_files too_long not_allowed empty unsupported].freeze

      attr_reader :code, :details

      class << self
        # One of a Marketplaces::Error; whatever else went wrong is :unexpected.
        def for(error, adapter_class)
          return error if error.is_a?(self)

          code, details = meaning(error, adapter_class)
          new(code, platform: adapter_class.title, **details.to_h)
        end

        private

        def meaning(error, adapter_class)
          case error
          when Error::Unauthorized then :not_connected
          when Error::Forbidden then forbidden(error, adapter_class)
          when Error::OverBudget then :over_budget
          when Error::EgressBlocked then [:address_blocked, { ends_at: error.retry_after&.seconds&.from_now }]
          when Error::Throttled then [:slow_down, { minutes: minutes(error.retry_after) }]
          when Error::ThreadClosed then :closed
          when Error::NotFound then :no_dialog
          when Error::Unreachable then :no_answer
          when Error::Refused then refused(error.reason, adapter_class.rules)
          when Error then error.outcome_unknown? ? :unknown : :unexpected
          else :unexpected
          end
        end

        def forbidden(error, adapter_class)
          return :application_refused if error.problem == :application_refused

          right = "#{adapter_class.key}.#{error.right || :unnamed}"
          [adapter_class.rights_by_role? ? :role_without_right : :no_right, { right: (right if I18n.exists?("#{SCOPE}.rights.#{right}", :en)) }]
        end

        # A symbol says which rule of the platform's the reply broke.
        def refused(reason, rules)
          return [:refused, { reason: reason }] unless reason.is_a?(Symbol)

          [reason, { types: rules.file_types, size: rules.file_size, limit: rules.files_per_reply }]
        end

        # Nil while "in a minute" is true.
        def minutes(seconds)
          (seconds / 60.0).ceil if seconds.to_i > 90
        end
      end

      # The message is the code alone: the details hold what somebody wrote.
      def initialize(code, **details)
        @code = code.to_sym
        @details = details
        super(@code.to_s)
      end

      # The same reason in a dialog of one of the platform's sites, by the name of
      # that site. A right is opened in the cabinet, which the sites share.
      def on(site)
        code == :no_right ? self : self.class.new(code, **details, platform: site)
      end

      # `rest`: a part of the reply has arrived. `zone`: the clock a time is told
      # by; without one the time says that it is of UTC. `on`: the adapter's class,
      # for the platform's own words and its name in the language.
      def sentence(locale, rest: false, zone: nil, on: nil)
        keys = [key, :other].flat_map { |one| [("rest.#{one}" if rest), one] }.compact
        own = keys.lazy.filter_map { |one| words(one, locale, zone, on) }.first
        because = details[:because]&.sentence(locale, rest: true, zone: zone, on: on)
        return own unless because

        "#{because}#{'.' unless because.match?(/[.!?…]\z/)} #{own}"
      end

      # Whether what is left has to be written anew.
      def anew?
        ANEW.include?(code) || details[:because]&.anew? || false
      end

      private

      def key
        return :slow_down_longer if code == :slow_down && details[:minutes]
        return :partly_anew if code == :partly && anew?
        return words(details[:reason], :en) ? details[:reason] : :blocked_silently if code == :blocked && details[:reason].is_a?(Symbol)

        key = code
        key = WITHOUT[key].last while WITHOUT.key?(key) && details[WITHOUT[key].first].blank?
        key
      end

      # In English where the account's language has none of ours.
      def words(key, locale, zone = nil, on = nil)
        paths = [("#{SCOPE}.platforms.#{on.key}.replies.#{key}" if on), "#{SCOPE}.replies.#{key}"].compact
        [locale, :en].product(paths).each do |language, path|
          said = I18n.t(path, locale: language, default: nil)
          next unless said.is_a?(String)

          return I18n.interpolate(said, time: time(zone), platform: name_in(said, language, on), **named(language))
        end
        nil
      end

      def named(locale)
        { right: right(locale), reason: details[:reason].to_s.squish.truncate(WORDS, omission: '…').delete_suffix('.'),
          fragment: details[:fragment], name: details[:name].to_s.truncate(NAME, omission: '…'), types: types, size: megabytes,
          limit: details[:limit], minutes: details[:minutes], sent: details[:sent], total: details[:total] }
      end

      # A dialog of one of the platform's sites is named by that site.
      def name_in(sentence, locale, on)
        given = details[:platform]
        return on.title_for(sentence, locale) if on && (given.nil? || given == on.title)

        given || I18n.t("#{SCOPE}.replies.marketplace", locale: locale, default: 'the marketplace')
      end

      def time(zone)
        ends_at = details[:ends_at] || return
        Budget.whole_minute(ends_at).in_time_zone(zone || 'UTC').strftime(zone ? '%H:%M' : '%H:%M UTC')
      end

      # As the platform's cabinet names it.
      def right(locale)
        path = "#{SCOPE}.rights.#{details[:right]}"
        I18n.t(path, locale: locale, default: nil) || I18n.t(path, locale: :en, default: '') if details[:right]
      end

      # "JPG, PNG, PDF".
      def types
        Array(details[:types]).map { |type| type.split('/').last.sub(/\Ajpeg\z/, 'jpg').upcase }.uniq.join(', ')
      end

      def megabytes
        (details[:size].to_f / 1.megabyte).round(1).to_s.delete_suffix('.0')
      end
    end
  end
end
