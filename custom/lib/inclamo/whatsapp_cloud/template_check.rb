# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # Whether a template message can go out, asked before Meta is: the template
    # is in the inbox's own list, approved, and every value it needs is given.
    # Chatwoot sends whatever it is told and leaves empty values out, so Meta's
    # refusal, or nothing at all, was the first to say so.
    class TemplateCheck
      VARIABLE = /\{\{\s*([^{}]+?)\s*\}\}/
      MEDIA = %w[IMAGE VIDEO DOCUMENT].freeze
      # What Chatwoot cuts out of a value (PopulateTemplateParametersService).
      CUT = /[<>"']/

      # `template_params` as a message or a campaign holds them.
      def initialize(channel, template_params)
        @channel = channel
        @params = template_params.to_h.deep_dup.with_indifferent_access
      end

      # Why it cannot go out, in the account's language, or nil. A message that
      # names no template at all is refused by Chatwoot itself.
      def problem
        return if name.blank?
        return words('template_missing', name: name, language: @params[:language]) if known.empty?
        return words('template_not_approved', name: name, status: known.first['status']) unless template

        place = [*empty_body, *empty_header, *empty_buttons].first
        words('template_value_missing', name: name, place: place) if place
      rescue ArgumentError => e
        bad_value(e)
      end

      # The same for a value Chatwoot refuses while it writes the message: a
      # link that is none, a code that is too long.
      def bad_value(error)
        words('template_bad_value', name: name, reason: SafeText.call(error.message, @channel))
      end

      private

      def name
        @params[:name]
      end

      # A template has one entry for each of its languages.
      def known
        @known ||= Array.wrap(@channel.message_templates).select do |one|
          one['name'] == name && one['language'].to_s.casecmp?(@params[:language].to_s)
        end
      end

      def template
        @template ||= known.find { |one| one['status'].to_s.casecmp?('approved') }
      end

      # The values as Chatwoot will read them, older shapes included and those
      # of the buttons at their places (ButtonValues).
      def values
        @values ||= ::Whatsapp::TemplateParameterConverterService.new(@params, template).normalize_to_enhanced['processed_params'].presence || {}
      end

      def empty_body
        empty_variables(component('BODY')['text'], values['body']).map { |variable| place('body', variable: "{{#{variable}}}") }
      end

      def empty_header
        header = component('HEADER')
        given = values['header'].presence || {}
        return [*(place('file') if given.values_at('media_url', 'media_type').any?(&:blank?))] if MEDIA.include?(header['format'].to_s.upcase)

        empty_variables(header['text'], given).map { |variable| place('header', variable: "{{#{variable}}}") }
      end

      # A value stands at the place of its button; the others need none.
      def empty_buttons
        given = Array.wrap(values['buttons'])
        Array.wrap(component('BUTTONS')['buttons']).each_with_index.filter_map do |button, index|
          place('button', button: button['text']) if ButtonValues.needed?(button) && (given[index].blank? || empty?(given[index]['parameter']))
        end
      end

      # Chatwoot sends numbered values in the order of their numbers. Whoever
      # named them otherwise is understood by that order, as before.
      def empty_variables(text, given)
        needed = text.to_s.scan(VARIABLE).flatten.uniq
        given = given.presence || {}
        unless named? || needed.intersect?(given.keys)
          in_order = given.sort_by { |key, _value| key.to_i }.map(&:last)
          given = needed.zip(in_order).to_h
        end
        needed.select { |variable| empty?(given[variable]) }
      end

      def named?
        template['parameter_format'].to_s.casecmp?('NAMED')
      end

      def empty?(value)
        (value.is_a?(String) ? value.gsub(CUT, '') : value).blank?
      end

      def component(type)
        Array.wrap(template['components']).find { |one| one['type'].to_s.casecmp?(type) } || {}
      end

      def place(key, **details)
        words("places.#{key}", **details)
      end

      def words(key, **details)
        Words.for(@channel.account, "send_errors.#{key}", **details)
      end
    end
  end
end
