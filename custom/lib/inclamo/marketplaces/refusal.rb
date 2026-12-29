# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Why a shop was not connected or its key not replaced, for the
    # administrator who asked (capability marketplace-connection). Nothing was
    # changed. The codes and their words: `inclamo.marketplaces.errors` of the
    # locale files.
    #   right  the symbol of the missing right, for :right_missing;
    #   field  the name of the form's field, for :field_missing and :day_impossible.
    class Refusal < StandardError
      attr_reader :code, :right, :field

      def initialize(code, right: nil, field: nil)
        super(code.to_s)
        @code = code
        @right = right
        @field = field
      end

      # Saves a connection in the block. That the shop is taken is said by the
      # model, and by the table's unique indexes to the later of two
      # administrators who connect it at the same moment. The database's own
      # message quotes the key's digest, so it does not come along.
      def self.when_taken
        yield
      rescue ActiveRecord::RecordNotUnique
        raise new(:connected_elsewhere), cause: nil
      rescue ActiveRecord::RecordInvalid => e
        taken = %i[credential_digest external_account_id].any? { |column| e.record&.errors&.of_kind?(column, :connected_elsewhere) }
        raise unless taken

        raise new(:connected_elsewhere), cause: nil
      end
    end
  end
end
