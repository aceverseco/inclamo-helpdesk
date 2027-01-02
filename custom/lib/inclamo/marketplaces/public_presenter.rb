# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # Public questions and reviews as the page shows them (capability
    # rozetka-questions-and-reviews). The rows are those of PublicEntries.
    class PublicPresenter
      # Stands for all that is shown of an entry's texts. An answer names it, so that
      # nothing is passed over which came or changed since: the words of a question,
      # and what became of an earlier answer.
      def self.seen(texts)
        shown = texts.reject(&:turned_down?).sort_by(&:id)
        Digest::SHA256.hexdigest(shown.map { |text| [text.id, text.shown_state, text.text, text.details] }.to_json)
      end

      # The shops there are, and what keeps their public texts from coming in: why a
      # shop was stopped, or what is wrong with the public lists of a connected one.
      # What is wrong with its chats is no matter of this page.
      def shops(connections)
        failing = Inclamo::MarketplaceFeed.in_trouble.where(connection_id: connections.map(&:id)).order(:id).group_by(&:connection_id)
        connections.map do |one|
          lists = public_lists(one)
          rows = failing[one.id].to_a.select { |row| lists.include?(row.key) }
          { **shop(one), status: one.status, **(one.connected? ? troubles(rows) : stopped(one)) }
        end
      end

      def list(rows)
        rows.map { |row| summary(row, texts_of(row)) }
      end

      # One entry with all its texts, whether it can be answered, and what an answer
      # to it goes along with (.seen).
      def detail(row)
        texts = texts_of(row)
        why = PublicStanding.new(row, texts).refusal
        summary(row, texts).merge(texts: texts.reject(&:turned_down?).map { |text| present(text) }, answer: { allowed: why.nil?, problem: why },
                                  seen: self.class.seen(texts))
      end

      private

      # All that is wrong, the worst first, each with which lists have it and since
      # when they all do: one may lack a right while the platform does not give the
      # other.
      def troubles(rows)
        known = Inclamo::MarketplaceConnection::TROUBLES
        groups = rows.group_by(&:problem).sort_by { |problem, _| known.index(problem) || known.size }
        { right_missing: groups.any? { |problem, _| problem == 'right_missing' },
          problems: groups.map { |problem, failing| trouble(problem, failing.filter_map(&:problem_at).max, failing.map(&:key)) } }
      end

      def stopped(connection)
        { right_missing: false, problems: connection.problem ? [trouble(connection.problem, connection.problem_at, [])] : [] }
      end

      def trouble(problem, since, lists)
        { problem: problem, problem_at: since&.utc&.iso8601, lists: lists }
      end

      # In the order of the scope `in_order`; they are loaded with the row.
      def texts_of(row)
        row.public_texts.sort_by { |text| [text.written_at, text.id] }
      end

      def public_lists(connection)
        Marketplaces.feeds(connection).select(&:public).map(&:key)
      end

      def shop(connection)
        { id: connection.id, name: connection.name, platform: connection.platform,
          title: Marketplaces.adapter_class(connection.platform).title, inbox_id: connection.inbox_id }
      end

      def summary(row, texts)
        first = texts.find { |text| !text.shop? && !text.erased? }
        answer = texts.select(&:shop?).reject(&:turned_down?).last
        { id: row.id, kind: PublicEntries.kind(row), shop: shop(row.connection), subject: subject(row), waits: row.waits,
          author_name: first.author_name, text: first.text, details: first.details, written_at: first.written_at.utc.iso8601,
          last_written_at: row.last_message_at.utc.iso8601, answer_state: answer&.shown_state }
      end

      def subject(row)
        { id: row.subject_id, title: row.subject_title, url: row.subject_url } if row.subject_type
      end

      def present(text)
        { id: text.id, author: text.author, author_name: name(text), here: text.ours?, erased: text.erased?, text: text.text, details: text.details,
          state: text.shown_state, reason: (text.reason if Inclamo::MarketplacePublicText::NOT_THERE.include?(text.state)),
          written_at: text.written_at.utc.iso8601 }
      end

      def name(text)
        text.shop? ? text.user&.available_name : text.author_name
      end
    end
  end
end
