# frozen_string_literal: true

module Inclamo
  module Comments
    # The contacts of one person that the helpdesk could not join (capability
    # social-comments). Somebody who comments first and writes to the Page
    # afterwards gets a second contact from Chatwoot, with the same id of the
    # platform; the other way round Mapping takes the contact that is there. Their
    # private message may stand under the second one as well. Deleting the person
    # reaches both.
    module SamePerson
      # commenter_id: the contact of the comments; direct_id: the one of the
      # Page's or the Instagram account's messages.
      PAIRS = <<~SQL.squish.freeze
        SELECT commenter.contact_id AS commenter_id, direct.contact_id AS direct_id
        FROM inclamo_comment_threads threads
        JOIN contact_inboxes commenter ON commenter.id = threads.contact_inbox_id
        JOIN contact_inboxes direct ON direct.source_id = threads.author_id
        JOIN inboxes ON inboxes.id = direct.inbox_id AND inboxes.account_id = threads.account_id
          AND inboxes.channel_type IN ('Channel::FacebookPage', 'Channel::Instagram')
        WHERE threads.account_id = :account_id
        UNION
        SELECT commenter.contact_id, conversations.contact_id
        FROM inclamo_comment_threads threads
        JOIN contact_inboxes commenter ON commenter.id = threads.contact_inbox_id
        JOIN inclamo_comments comments ON comments.thread_id = threads.id
        JOIN messages ON messages.id = comments.direct_message_id
        JOIN conversations ON conversations.id = messages.conversation_id
        WHERE threads.account_id = :account_id
      SQL

      module_function

      # Those contacts and every other one of the same people.
      def contact_ids(account_id, contact_ids)
        known = contact_ids.to_a
        loop do
          found = pairs(account_id, 'commenter_id IN (:ids) OR direct_id IN (:ids)', known).flatten.uniq - known
          return known if found.empty?

          known += found
        end
      end

      # The contacts of the comments of the person who is this contact in the
      # direct messages.
      def commenter_ids(account_id, contact_id)
        pairs(account_id, 'direct_id IN (:ids)', [contact_id]).map(&:first).uniq - [contact_id]
      end

      def pairs(account_id, condition, ids)
        return [] if ids.empty?

        query = ["SELECT commenter_id, direct_id FROM (#{PAIRS}) pairs WHERE #{condition}", { account_id: account_id, ids: ids }]
        ApplicationRecord.connection.select_rows(ApplicationRecord.sanitize_sql(query))
      end
      private_class_method :pairs
    end
  end
end
