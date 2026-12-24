# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # The values of a template's buttons, each at the place of its button: by
    # that place Chatwoot names the button to Meta. The dashboard writes null for
    # a button without a value, but Rails takes the nulls out of every list a
    # request brings, so messages and campaigns hold the values one after the
    # other. They are put back whenever they are read, for the check
    # (TemplateCheck) and for sending alike: this is prepended to
    # ::Whatsapp::TemplateParameterConverterService, which both read them
    # through, in custom/config/overlay.rb.
    module ButtonValues
      def self.needed?(button)
        type = button['type'].to_s.upcase
        type == 'COPY_CODE' || (type == 'URL' && button['url'].to_s.match?(TemplateCheck::VARIABLE))
      end

      # Each value goes to the next button that needs one of its type. nil when
      # they do not fit so, or still have their empty places: then they stand
      # where whoever wrote them put them. Values that are all there and at their
      # places already stay there.
      def self.placed(values, buttons)
        return if values.any?(&:nil?)

        from = 0
        values.each_with_object([]) do |value, placed|
          place = (from...buttons.size).find { |index| needed?(buttons[index]) && value['type'].to_s.casecmp?(buttons[index]['type'].to_s) }
          return nil if place.nil?

          placed[place] = value
          from = place + 1
        end
      end

      # The message or campaign itself is left as it is.
      def normalize_to_enhanced
        params = super
        given = params['processed_params']['buttons']
        return params if given.blank? || @template.blank?

        component = Array.wrap(@template['components']).find { |one| one['type'].to_s.casecmp?('BUTTONS') } || {}
        placed = ButtonValues.placed(given, Array.wrap(component['buttons']))
        placed ? params.merge('processed_params' => params['processed_params'].merge('buttons' => placed)) : params
      end
    end
  end
end
