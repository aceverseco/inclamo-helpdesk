# frozen_string_literal: true

# The help center of its own an account of a website has (Inclamo::SiteMove) is
# deleted before the pages of a site are moved into it or after that, never
# meanwhile: Chatwoot looks which articles it has before it deletes it, and those
# made after the look would stay, in no help center.
#
# The link to the site at the top of its pages is an address, and no script.
#
# Included through Chatwoot's extension hook,
# `Portal.include_mod_with('Concerns::Portal')` (at the end of app/models/portal.rb).
module Custom::Concerns::Portal
  extend ActiveSupport::Concern

  NO_ADDRESS = /\A(javascript|data|vbscript):/i

  included do
    before_destroy :inclamo_wait_for_the_move_of_the_site, prepend: true
    validate :inclamo_homepage_is_an_address, if: :homepage_link_changed?
  end

  private

  # A browser leaves out the signs that are not seen.
  def inclamo_homepage_is_an_address
    errors.add(:homepage_link, :invalid) if homepage_link.to_s.gsub(/[[:space:][:cntrl:]]/, '').match?(NO_ADDRESS)
  end

  # The move has its row locked as long as it writes.
  def inclamo_wait_for_the_move_of_the_site
    Inclamo::SiteMove.lock.find_by(portal_id: id) if account && Inclamo::HelpCenterDoor.of_a_website?(account)
  end
end
