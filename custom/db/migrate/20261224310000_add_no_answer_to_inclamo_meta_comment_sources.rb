# frozen_string_literal: true

# What happens to a question the AI service has no answer to, as an
# administrator chose for the source (capability meta-comment-handoff): the team
# gets it, as with every source set up before there was a choice, or it stays
# without a reply. A column of its own and not one of the `modes`: it is no kind
# of comment, and it is the one choice that can be changed after the start.
class AddNoAnswerToInclamoMetaCommentSources < ActiveRecord::Migration[7.1]
  def change
    add_column :inclamo_meta_comment_sources, :no_answer, :string, null: false, default: 'staff'
    add_check_constraint :inclamo_meta_comment_sources, "no_answer IN ('staff', 'skip')", name: 'inclamo_meta_comment_sources_no_answer'
  end
end
