# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The words that end every public text that began as the agent's, a draft a
      # person edited included (capability social-comments). The helpdesk adds
      # them, never the model, in the comment's language; a language without words
      # of its own here gets the English ones. A reply a person typed has none.
      module Marker
        DEFAULT = '(AI assistant)'
        WORDS = {
          'ar' => '(مساعد ذكاء اصطناعي)', 'bg' => '(ИИ асистент)', 'cs' => '(AI asistent)', 'da' => '(AI-assistent)', 'de' => '(KI-Assistent)',
          'el' => '(βοηθός AI)', 'en' => DEFAULT, 'es' => '(asistente de IA)', 'et' => '(AI-assistent)', 'fi' => '(tekoälyavustaja)',
          'fr' => '(assistant IA)', 'he' => '(עוזר AI)', 'hr' => '(AI asistent)', 'hu' => '(MI-asszisztens)', 'it' => '(assistente IA)',
          'ja' => '(AIアシスタント)', 'ko' => '(AI 어시스턴트)', 'lt' => '(DI asistentas)', 'lv' => '(MI asistents)', 'nb' => '(AI-assistent)',
          'nl' => '(AI-assistent)', 'no' => '(AI-assistent)', 'pl' => '(asystent AI)', 'pt' => '(assistente de IA)', 'ro' => '(asistent AI)',
          'ru' => '(ИИ-ассистент)', 'sk' => '(AI asistent)', 'sl' => '(AI-asistent)', 'sr' => '(AI asistent)', 'sv' => '(AI-assistent)',
          'tr' => '(yapay zeka asistanı)', 'uk' => '(ШІ-асистент)', 'zh' => '(AI助手)'
        }.freeze

        module_function

        # `language` is BCP 47: its first part is the language itself.
        def for(language)
          WORDS.fetch(language.to_s.split('-').first.to_s.downcase, DEFAULT)
        end

        # The text with one marker at its end, whichever it ended with before.
        def add(text, language)
          "#{remove(text)} #{self.for(language)}"
        end

        def remove(text)
          text = text.to_s.strip
          found = WORDS.each_value.find { |words| text.end_with?(words) }
          found ? text.delete_suffix(found).rstrip : text
        end
      end
    end
  end
end
