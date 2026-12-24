# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # A template as an administrator wrote it: a text with numbered variables,
    # without a header, buttons or files. Refuses what Meta is known to refuse,
    # with words that say what to correct.
    class TemplateDraft
      NAME = /\A[a-z0-9_]{1,512}\z/
      # The satisfaction survey names its own templates so, and the composer
      # offers none of that name.
      SURVEY = ::CsatTemplateNameService::CSAT_BASE_NAME
      # The shape of Meta's codes: en, pt_BR, fil. Which of them there are, Meta knows.
      LANGUAGE = /\A[a-z]{2,3}(_[A-Z]{2})?\z/
      CATEGORIES = %w[UTILITY MARKETING].freeze
      BODY_LIMIT = 1024
      VARIABLE = /\{\{(\d+)\}\}/
      VARIABLE_AT_END = /\A#{VARIABLE}|#{VARIABLE}\z/

      attr_reader :name, :language

      def initialize(name:, language:, category:, body:, samples:)
        @name = name
        @language = language
        @category = category
        @body = body.gsub(/\r\n?/, "\n").strip if text?(body)
        @samples = samples.nil? ? [] : samples
        check!
      end

      # The body of the request to Meta.
      def payload
        example = { example: { body_text: [@samples.map(&:strip)] } } if @samples.any?
        { name: @name, language: @language, category: @category, components: [{ type: 'BODY', text: @body, **example.to_h }] }
      end

      private

      # The first field that is wrong is named; the samples need a right text.
      def check!
        wrong = %w[name language category body samples].find { |field| !send("#{field}_right?") }
        raise Templates::Refused, "invalid_#{wrong}" if wrong
      end

      def name_right?
        @name.is_a?(String) && @name.match?(NAME) && !@name.start_with?(SURVEY)
      end

      def language_right?
        @language.is_a?(String) && @language.match?(LANGUAGE)
      end

      def category_right?
        CATEGORIES.include?(@category)
      end

      # The variables are numbered from 1 in the order they first appear, none
      # is at either end, and no braces are left over from a mistyped one.
      def body_right?
        return false unless @body && @body.length <= BODY_LIMIT

        variables == (1..variables.size).map(&:to_s) && !@body.match?(VARIABLE_AT_END) && !@body.gsub(VARIABLE, '').match?(/\{\{|\}\}/)
      end

      def samples_right?
        @samples.is_a?(Array) && @samples.size == variables.size && @samples.all? { |sample| text?(sample) }
      end

      def variables
        @variables ||= @body.scan(VARIABLE).flatten.uniq
      end

      # The database holds no text with a zero byte in it.
      def text?(value)
        value.is_a?(String) && value.present? && value.exclude?("\0")
      end
    end
  end
end
