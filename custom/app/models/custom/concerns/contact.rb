# frozen_string_literal: true

# A contact is deleted at once, and its conversations and inboxes by jobs that
# follow. What the AI proposed in those conversations and what staff verified
# about the shopper would hold them back (Inclamo::Erasure::References), so it
# goes with the contact, in the same transaction. A contact that is merged into
# another has handed its conversations over by then, and nothing goes.
#
# Included through Chatwoot's extension hook,
# `Contact.include_mod_with('Concerns::Contact')` (app/models/contact.rb:248).
module Custom::Concerns::Contact
  extend ActiveSupport::Concern

  included do
    before_destroy :inclamo_remove_what_holds_back, prepend: true
  end

  private

  def inclamo_remove_what_holds_back
    Inclamo::Erasure::References.delete_rows_holding(self)
  end
end
