# frozen_string_literal: true

# The account's Facebook Pages and Instagram accounts with comments, what the
# account may use, and the store's switch of each (capability social-comments).
# Every member may list them; only administrators change them.
class Api::V1::Accounts::Inclamo::CommentAccountsController < Api::V1::Accounts::Inclamo::CommentsController
  include ::Inclamo::RequireAdministrator

  before_action -> { refuse_unless_administrator('inclamo.comments.errors.forbidden') }, except: [:index]

  # GET .../comments/accounts
  def index
    not_built_yet
  end

  # PATCH .../comments/accounts/:id {"enabled": false}
  def update
    not_built_yet
  end

  # POST .../comments/accounts/:id/recheck: asks the platform again now.
  def recheck
    not_built_yet
  end
end
