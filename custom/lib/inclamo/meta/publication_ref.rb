# frozen_string_literal: true

module Inclamo
  module Meta
    # The name a publication travels under between the helpdesk and the
    # browser: its account, network, source and id, signed when the helpdesk
    # itself listed it. An id of the browser's own is never accepted. It gives
    # no access: whoever sends it must be able to see the source now.
    module PublicationRef
      Place = Struct.new(:network, :source_id, :publication_id, keyword_init: true)

      def self.issue(account_id, publication)
        return unless publication.bindable?

        verifier.generate([account_id, publication.source.network, publication.source.external_id, publication.id])
      end

      # The place a ref of this account names, or nil.
      def self.read(account_id, ref)
        issued_for, network, source_id, publication_id = verifier.verified(ref) if ref.is_a?(String)
        Place.new(network: network, source_id: source_id, publication_id: publication_id) if issued_for == account_id
      end

      def self.verifier
        key = Rails.application.key_generator.generate_key('inclamo meta publication')
        ActiveSupport::MessageVerifier.new(key, digest: 'SHA256', serializer: JSON, url_safe: true)
      end
      private_class_method :verifier
    end
  end
end
