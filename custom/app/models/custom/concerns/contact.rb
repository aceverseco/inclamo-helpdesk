# frozen_string_literal: true

# Somebody who commented before they wrote to the Page is two contacts
# (Inclamo::Comments::SamePerson). Deleting the one with their direct messages
# deletes the other one too, with their comments (capability social-comments).
#
# Included through Chatwoot's extension hook,
# `Contact.include_mod_with('Concerns::Contact')` (app/models/contact.rb:248).
module Custom::Concerns::Contact
  extend ActiveSupport::Concern

  included do
    # Chatwoot deletes the contact's inbox entries later, in the background, so
    # they still say who it was. The row itself is gone, so two contacts that
    # lead to each other end here.
    after_destroy :inclamo_delete_commenter
  end

  private

  def inclamo_delete_commenter
    self.class.where(id: Inclamo::Comments::SamePerson.commenter_ids(account_id, id)).find_each(&:destroy!)
  end
end
