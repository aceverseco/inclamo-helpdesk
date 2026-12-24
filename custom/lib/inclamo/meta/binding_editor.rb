# frozen_string_literal: true

module Inclamo
  module Meta
    # Replaces and clears the choice of one publication. Whoever writes names
    # the revision they saw: another one means someone else has changed the
    # choice since, and nothing is written over it. Nothing is announced
    # either: no event, no job, no message follows from a choice.
    class BindingEditor
      # `current` is the binding as it is now, nil when there is none.
      class Conflict < StandardError
        attr_reader :current

        def initialize(current)
          super('the binding was changed since it was read')
          @current = current
        end
      end

      def initialize(account_id:, place:, user:)
        @scope = MetaPostBinding.where(account_id: account_id, **place.to_h)
        @user = user
      end

      def current
        @scope.first
      end

      # The binding, when `revision` is still its revision.
      def seen!(revision)
        current.tap { |binding| raise Conflict, binding unless binding&.revision.to_i == revision }
      end

      # `choice`: { product_gid: } or { url: }; empty to clear. The choice
      # that is there already changes nothing, not even the revision.
      def write!(revision:, choice: {})
        choice = { product_gid: nil, url: nil, **choice }
        MetaPostBinding.transaction do
          binding = @scope.lock.first
          raise Conflict, binding unless binding&.revision.to_i == revision

          binding ||= @scope.new(revision: 0)
          binding.update!(**choice, revision: revision + 1, updated_by: @user) unless binding.choice == choice
          binding
        end
      rescue ActiveRecord::RecordNotUnique
        # Two people chose for the first time at once: the other was first.
        raise Conflict, current
      end
    end
  end
end
