# frozen_string_literal: true

# The help center of its own an account of a website has (Inclamo::SiteMove) is
# deleted before the pages of a site are moved into it or after that, never
# meanwhile: Chatwoot looks which articles it has before it deletes it, and those
# made after the look would stay, in no help center.
#
# Included through Chatwoot's extension hook,
# `Portal.include_mod_with('Concerns::Portal')` (at the end of app/models/portal.rb).
module Custom::Concerns::Portal
  extend ActiveSupport::Concern

  included { before_destroy :inclamo_wait_for_the_move_of_the_site, prepend: true }

  private

  # The move has its row locked as long as it writes.
  def inclamo_wait_for_the_move_of_the_site
    Inclamo::SiteMove.lock.find_by(portal_id: id) if account && Inclamo::HelpCenterDoor.of_a_website?(account)
  end
end
