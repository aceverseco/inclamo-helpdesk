# frozen_string_literal: true

module Inclamo
  module Meta
    # Meta's notices of comments, out of deliveries whose signature was checked
    # (FacebookCommentHook, InstagramCommentHook). A notice only says which
    # comment to look at: it is written down before Meta is told that it was
    # taken, and every account that set the source up then reads the comment with
    # its own access, so none gets comments through another account's.
    module CommentEvents
      # What a Page's feed says of a comment.
      FACEBOOK_VERBS = {
        'add' => 'written', 'edit' => 'changed', 'edited' => 'changed', 'hide' => 'changed', 'unhide' => 'changed',
        'remove' => 'removed', 'delete' => 'removed'
      }.freeze
      # Instagram tells of a comment once, when it is written. Those of a live
      # video can be answered only while it is on air, and are nobody's here.
      INSTAGRAM_COMMENTS = 'comments'
      INSTAGRAM_FIELDS = [INSTAGRAM_COMMENTS, 'live_comments'].freeze
      TIME_LIMIT = 10 # seconds for one account's reading

      module_function

      # Writes the notices among these entries down and has them followed. Those
      # of a source that nobody receives comments of leave no trace.
      def take(network, entries)
        found = Array.wrap(entries).grep(Hash).flat_map { |entry| notices(network, entry) }
        return if found.empty?

        wanted = setups(network, found.pluck(:source_id)).map(&:source_id)
        write(found.select { |one| wanted.include?(one[:source_id]) }).reject(&:done_at).each { |event| CommentEventJob.perform_later(event.id) }
      end

      # Instagram's entries without the comments; one that holds nothing else is left out.
      def without_comments(entries)
        entries.filter_map { |entry| entry.is_a?(Hash) && entry['changes'].present? ? rest_of(entry) : entry }
      end

      def private_messages?(entries)
        Array.wrap(entries).grep(Hash).any? { |entry| entry['messaging'].present? || entry['standby'].present? }
      end

      # Brings the comment of an event into every setup of its source. False
      # when Meta did not answer for one of them, or it could not be written.
      def follow(event)
        setups(event.network, event.source_id).map { |setup| follow_in(setup, event) }.all?
      end

      def setups(network, source_ids)
        MetaCommentSource.where(network: network, source_id: source_ids).includes(inbox: :channel).select(&:wanted?)
      end

      def rest_of(entry)
        others = Array.wrap(entry['changes']).reject { |change| change.is_a?(Hash) && INSTAGRAM_FIELDS.include?(change['field']) }
        return entry.merge('changes' => others) if others.any?

        entry.except('changes') if private_messages?([entry])
      end

      # All of them or, when one cannot be written, none.
      def write(notices)
        MetaCommentEvent.transaction do
          notices.map do |one|
            MetaCommentEvent.create_or_find_by!(one.except(:publication_id)) { |event| event.publication_id = one[:publication_id] }
          end
        end
      end

      def notices(network, entry)
        Array.wrap(entry['changes']).filter_map do |change|
          value = change['value'] if change.is_a?(Hash)
          facts = network == 'facebook' ? feed(change, value) : instagram(change, value) if value.is_a?(Hash)
          { network: network, source_id: entry['id'].to_s, sent_at: time(entry['time']), **facts } if facts && facts[:comment_id].present?
        end
      end

      def feed(change, value)
        verb = FACEBOOK_VERBS[value['verb']]
        return unless verb && change['field'] == PageSubscription::COMMENTS && value['item'] == 'comment'

        { comment_id: value['comment_id'].to_s, publication_id: value['post_id']&.to_s, verb: verb }
      end

      # Meta's pages call the comment's id by two names.
      def instagram(change, value)
        return unless change['field'] == INSTAGRAM_COMMENTS

        { comment_id: (value['id'] || value['comment_id']).to_s, publication_id: value.dig('media', 'id')&.to_s, verb: 'written' }
      end

      # In seconds, or in milliseconds as with private messages.
      def time(value)
        seconds = value.to_i
        seconds /= 1000 if seconds > 100_000_000_000
        seconds.positive? ? Time.zone.at(seconds) : Time.current
      end

      def follow_in(setup, event)
        intake = CommentIntake.new(setup)
        if event.verb == 'removed'
          intake.remove(event.comment_id, at: event.sent_at)
          return true
        end

        reader = CommentReader.new(setup, deadline: Deadline.new(TIME_LIMIT))
        received = reader.access.receive
        bring(setup, reader, intake, event) if received
        !received.nil?
      rescue Error => e
        Rails.logger.warn("Inclamo: notice #{event.id} of a comment was not followed for #{setup.source}. #{e.message}")
        !e.silent?
      rescue ActiveRecord::RecordNotFound
        true # The setup went meanwhile, with its inbox.
      rescue StandardError => e
        # The other accounts get theirs.
        Rails.logger.error("Inclamo: notice #{event.id} of a comment was not followed for #{setup.source}. #{e.class}")
        false
      end

      # A comment that is not there any more is deleted. Of one that nobody has
      # read nothing is written down: Meta says the same of a comment it does
      # not show to this access now, and a mark would keep it out for good.
      def bring(setup, reader, intake, event)
        comment = reader.one(event.comment_id)
        if comment.nil?
          intake.remove(event.comment_id, at: event.sent_at) if setup.comments.exists?(external_id: event.comment_id)
          return
        end

        publication = reader.publication(event.publication_id || comment.publication_id)
        intake.take(publication, [comment]) if publication
      end
      private_class_method :setups, :rest_of, :write, :notices, :feed, :instagram, :time, :follow_in, :bring
    end
  end
end
