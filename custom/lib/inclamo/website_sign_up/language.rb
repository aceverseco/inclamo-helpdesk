# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # The language of the sign-up page and of the account made on it: the one
    # the person chose there, else the one of the two their browser puts first,
    # else English.
    module Language
      ALL = %w[en uk].freeze

      module_function

      def of(chosen, accepted)
        ALL.include?(chosen) ? chosen : preferred(accepted) || ALL.first
      end

      # `Accept-Language`: `uk-UA,uk;q=0.9,en;q=0.8`. A language with a weight of
      # 0 is one the browser refuses; of equal ones the first counts.
      def preferred(accepted)
        ranked = accepted.to_s.split(',').filter_map.with_index do |range, place|
          tag, *parameters = range.split(';').map(&:strip)
          code = tag.to_s.downcase.split('-').first
          weight = weight_of(parameters)
          [-weight, place, code] if ALL.include?(code) && weight.positive?
        end
        ranked.min&.last
      end

      def weight_of(parameters)
        given = parameters.find { |parameter| parameter.start_with?('q=') }
        given ? given.delete_prefix('q=').to_f : 1.0
      end
      private_class_method :preferred, :weight_of
    end
  end
end
