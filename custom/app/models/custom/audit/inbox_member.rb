# frozen_string_literal: true

# Who joins or leaves a Page's inbox joins or leaves the inboxes of its
# comments (capability social-comments, Inclamo::Comments::Connections).
#
# Included through Chatwoot's only extension hook in the class,
# `InboxMember.include_mod_with('Audit::InboxMember')`
# (app/models/inbox_member.rb:44), hence the name; nothing is audited here.
module Custom::Audit::InboxMember
  extend ActiveSupport::Concern

  included do
    after_create_commit :inclamo_join_comments
    after_destroy_commit :inclamo_leave_comments
  end

  private

  def inclamo_join_comments
    Inclamo::Comments::Connections.member_added(self)
  end

  def inclamo_leave_comments
    Inclamo::Comments::Connections.member_removed(self)
  end
end
