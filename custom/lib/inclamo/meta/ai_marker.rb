# frozen_string_literal: true

module Inclamo
  module Meta
    # The words that end every public reply that began as the AI's, also when a
    # person has changed it (capability meta-comment-drafts). They stand in the
    # locale files and are put there when the reply is sent, so that nobody
    # leaves them out.
    module AiMarker
      # Those the words are translated into, the first for all the others.
      LANGUAGES = %w[en uk].freeze

      module_function

      # `language`: as the AI service names it, "uk" or "uk-UA"; may be nil.
      def in(language)
        locale = LANGUAGES.find { |one| one == language.to_s.downcase[/\A[a-z]+/] } || LANGUAGES.first
        I18n.t('inclamo.meta_comment_threads.ai_marker', locale: locale)
      end

      def add(text, language)
        "#{text} #{self.in(language)}"
      end

      # The text without those that somebody has written at its end themselves.
      def strip(text)
        markers = LANGUAGES.map { |one| self.in(one).downcase }
        text = text.to_s.strip
        while (marker = markers.find { |one| text.downcase.end_with?(one) })
          text = text[0...-marker.length].strip
        end
        text
      end
    end
  end
end
