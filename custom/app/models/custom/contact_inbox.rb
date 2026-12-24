# frozen_string_literal: true

# A deleted contact's comments go with it (capability social-comments,
# Inclamo::CommentThread.forget!). Prepended to ContactInbox through the
# extension hook Chatwoot calls at the end of the model.
module Custom::ContactInbox
  extend ActiveSupport::Concern

  prepended do
    before_destroy :inclamo_forget_comments, prepend: true
  end

  private

  def inclamo_forget_comments
    Inclamo::CommentThread.forget!(Inclamo::CommentThread.where(contact_inbox_id: id))
  end
end
