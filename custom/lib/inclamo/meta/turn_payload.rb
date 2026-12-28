# frozen_string_literal: true

module Inclamo
  module Meta
    # What the AI service is told of one turn (docs/ai-connector.md §1.7), and
    # nothing beside it: what stands under the post for everybody, without
    # saying who wrote it, and the product or link of the post. No name or id of
    # the shopper, no other shopper's comment, no private message, note, order
    # or contact.
    class TurnPayload
      # Comments of the same thread before the question.
      EARLIER = 20
      # Instagram's longest caption; Facebook takes far longer ones.
      CAPTION = 2200
      SOMEBODY = '@…'

      def initialize(turn, facts)
        @turn = turn
        @facts = facts
        @thread = turn.thread
        @post = @thread.post
        @setup = @thread.source
      end

      def to_h
        {
          turn_id: @turn.uuid, asked_by: @turn.asked_by, source: { network: @setup.network, name: @setup.inbox.name }, post: post,
          comments: questions.map { |one| { id: one.id, text: words(one), written_at: time(one.written_at) } },
          earlier: earlier.map { |one| { from: one.store? ? 'store' : 'shopper', text: words(one), written_at: time(one.written_at) } },
          reply: { max_length: AiText.room(@turn.comment), language: nil }
        }
      end

      private

      def post
        { kind: @post.kind, caption: @post.caption&.first(CAPTION), permalink: @post.permalink, published_at: time(@post.published_at),
          product: @facts.told, link: @facts.link }
      end

      def questions
        @questions ||= @thread.comments.where(id: @turn.covers).order(:written_at, :id).to_a
      end

      # What this shopper and the store said to each other. What the shopper
      # said to others, and what somebody has hidden, is not a part of it.
      def earlier
        @thread.comments.where(kind: %w[question store], state: 'visible').where.not(id: @turn.covers).order(:written_at, :id).last(EARLIER)
      end

      # Whoever the text calls is left out: the shopper, whom the store may have
      # addressed, and others that either of them has tagged. Somebody named in a
      # word like any other is not known to be a person.
      def words(comment)
        text = without_tagged(comment).gsub(Regexp.union(PublicText::EMAIL, AiText::NAME), SOMEBODY)
        name = @thread.author_name.to_s.strip
        return text if name.empty?

        # The store calls people by the first name alone, in Ukrainian with an end
        # of its own. In the shopper's own words that may be a word like any
        # other: "rose", "summer".
        names = [/#{Regexp.escape(name)}/i, *(name.split.select { |part| part.length > 1 }.map { |part| /#{WordForms.of(part)}/ } if comment.store?)]
        text.gsub(/(?<![[:alnum:]])#{Regexp.union(names)}(?![[:alnum:]])/, SOMEBODY)
      end

      # Facebook writes the tagged by their full names, without a sign.
      def without_tagged(comment)
        comment.tagged.sort.reverse.each_with_object(comment.text.to_s.dup) do |(from, length), text|
          text[from, length] = SOMEBODY if from + length <= text.length
        end
      end

      def time(value)
        value&.utc&.iso8601
      end
    end
  end
end
