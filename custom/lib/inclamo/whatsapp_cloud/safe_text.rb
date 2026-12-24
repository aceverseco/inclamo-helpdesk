# frozen_string_literal: true

module Inclamo
  module WhatsappCloud
    # A text of Meta's, or of a failed call to Meta, before it is stored, shown
    # or logged: without the channel's own secrets and without anything that
    # looks like a token or an app's secret, whoever it belongs to.
    module SafeText
      CUT = '[FILTERED]'
      # Anything shorter would be found inside ordinary words and numbers.
      SHORTEST = 6

      NAMES = 'access_token|input_token|fb_exchange_token|client_secret|app_secret|appsecret_proof|api_key|verification_pin'
      SHAPES = [
        # Parameters of an address or a form, and of a JSON body.
        /(?:#{NAMES})=\K[^\s&"'<>]+/i,
        /(?:#{NAMES})\\?"\s*(?::|=>)\s*\\?"\K[^"]+/i,
        /\bBearer \K[^\s"']+/i,
        # An app's own token: its id and its secret.
        /\b\d{5,}(?:\||%7C)[\w-]{8,}/i,
        # Tokens of Facebook and Instagram logins, system users included.
        /\b(?:EAA|IGAA|IGQ)[\w-]{8,}/,
        # An app's secret (32), the proof made with it (64).
        /\b(?:\h{64}|\h{32})\b/
      ].freeze

      # `channel` may be left out; `also` names secrets no channel holds yet.
      def self.call(text, channel = nil, also: [])
        safe = text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        secrets(channel, also).each { |secret| safe = safe.gsub(secret, CUT) }
        SHAPES.reduce(safe) { |rest, shape| rest.gsub(shape, CUT) }
      end

      # Each secret as it is, as an address holds it and as Ruby prints it.
      def self.secrets(channel, also)
        values = Secrets.values(channel.try(:provider_config)) + [channel.try(:business_management_token), *also].map(&:to_s)
        forms = values.flat_map { |value| [value, value.strip, CGI.escape(value), ERB::Util.url_encode(value), value.inspect[1..-2]] }
        forms.uniq.select { |form| form.length >= SHORTEST }.sort_by { |form| -form.length }.map do |form|
          form.match?(/\A\d+\z/) ? /(?<!\d)#{form}(?!\d)/ : form
        end
      end
      private_class_method :secrets
    end
  end
end
