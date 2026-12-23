# frozen_string_literal: true

module Inclamo
  module Comments
    module Agent
      # An action as the agent proposes it (POST …/comment/actions,
      # docs/ai-connector.md §5.6), read and checked for its form. Its `text` is the
      # plain one everybody would read: that one is checked, kept and sent.
      class Request
        # BCP 47, as the languages of comments are written.
        LANGUAGE = /\A[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,3}\z/
        # Longer than any platform takes.
        TEXT_LIMIT = 4_000
        FIELDS = %i[comment_id category language action text product_id variant_id introduction].freeze

        attr_reader(*FIELDS)

        # Raises NotTaken when a field is missing or unknown.
        def initialize(params)
          FIELDS.each { |name| instance_variable_set("@#{name}", said(params[name])) }
          raise NotTaken.invalid_request unless valid?

          @text = PlainText.of(@text).presence if @text
          raise NotTaken.invalid_request unless whole?
        end

        def reply?
          action == Inclamo::CommentProposal::REPLY
        end

        def private?
          Inclamo::CommentProposal::PRIVATE.include?(action)
        end

        def product?
          action == Inclamo::CommentProposal::SEND_PRODUCT
        end

        private

        def said(value)
          value.to_s.delete("\u0000").strip.presence if value.is_a?(String) || value.is_a?(Integer)
        end

        def valid?
          comment_id.to_s.match?(/\A\d{1,18}\z/) && Inclamo::CommentMode::CATEGORIES.include?(category) && language.to_s.match?(LANGUAGE) &&
            Inclamo::CommentProposal::ACTIONS.include?(action) && [text, introduction].compact.all? { |one| one.length <= TEXT_LIMIT }
        end

        # What the action needs beside the comment.
        def whole?
          return text.present? if reply?
          return true unless private?

          introduction.present? && (product? ? Product.gid('Product', product_id).present? : text.present?)
        end
      end
    end
  end
end
