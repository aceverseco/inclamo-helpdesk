# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # The store's modes of the categories (Inclamo::CommentMode), changed by an
      # administrator, with who did it and when (capability social-comments).
      module Modes
        module_function

        # `mode` and `automatic_replies` are what was asked for; nil leaves it.
        # Automatic public replies are turned on only once the category earned
        # them, and then the category goes by itself. Any other mode turns them
        # off, and they are earned again from the drafts that follow.
        def change!(account, category, user:, mode: nil, automatic_replies: nil)
          raise NotAllowed.new(:unknown_category, http_status: :not_found) unless Inclamo::CommentMode::CATEGORIES.include?(category)
          raise NotAllowed, :unknown_mode unless mode.nil? || Inclamo::CommentMode::MODES.include?(mode)

          record = Inclamo::CommentMode.for(account.id, category)
          mode ||= automatic_replies ? Inclamo::CommentMode::AUTO : record.mode
          automatic = automatic_replies.nil? ? record.automatic_replies : automatic_replies
          automatic = false unless mode == Inclamo::CommentMode::AUTO
          raise NotAllowed, :not_earned if automatic && !record.automatic_replies && !earned?(account, category)

          record.update!(mode: mode, automatic_replies: automatic, changed_by: user, changed_at: Time.current)
          record
        end

        def earned?(account, category)
          Earned.counts(account.id).fetch(category, Earned::NONE).earned?
        end
        private_class_method :earned?
      end
    end
  end
end
