# frozen_string_literal: true

# One dialog of a connected shop on its marketplace (capability
# marketplace-inbound), with the conversation that holds it here. It waits to
# be read while what the platform last showed of it (`seen_marker`) is not what
# was filed (`read_marker`), so nothing is lost with whoever saw it first.
#
# The row outlives its conversation: with the keys of its messages it keeps a
# deleted dialog from being filed again.
#
# A row of the kind `question` or `review` is no dialog but what a buyer wrote for
# everybody (capability rozetka-questions-and-reviews): its texts are
# `public_texts`, and it never has a conversation, a buyer or a marker, so it
# never waits to be read. `closed` says that it is not published now, so that no
# answer can stand under it, and `last_message_at` when a buyer wrote last.
class Inclamo::MarketplaceThread < ApplicationRecord
  # The key that marks where the erased part of a dialog ends (.forget!).
  ERASED = 'erased'
  SUBJECT = %w[subject_type subject_id subject_title subject_url].freeze

  belongs_to :connection, class_name: 'Inclamo::MarketplaceConnection', inverse_of: :threads
  belongs_to :conversation, optional: true
  has_many :message_keys, class_name: 'Inclamo::MarketplaceMessageKey', foreign_key: :thread_id, inverse_of: :thread, dependent: :delete_all

  # With this row (thread_id, ON DELETE CASCADE).
  has_many :public_texts, class_name: 'Inclamo::MarketplacePublicText', foreign_key: :thread_id, inverse_of: :thread, dependent: :delete_all

  # Saved after its conversation, so this comes after Chatwoot has told of that
  # one (Inclamo::Marketplaces::Filing::Untold).
  after_commit :told!, on: [:create, :update], if: -> { untold? && saved_change_to_untold? }

  validates :external_id, presence: true, uniqueness: { scope: [:connection_id, :site, :kind] }
  validates :kind, inclusion: { in: Inclamo::Marketplaces::Values::THREAD_KINDS }
  validates :subject_type, inclusion: { in: Inclamo::Marketplaces::Values::SUBJECT_TYPES }, allow_nil: true

  scope :public_entries, -> { where(kind: Inclamo::Marketplaces::Values::PUBLIC_KINDS) }
  scope :waiting, -> { where("#{table_name}.seen_marker IS DISTINCT FROM #{table_name}.read_marker") }
  # Those that failed wait for their time.
  scope :due, -> { where(read_after: nil).or(where(read_after: ..Time.current)) }
  # Those the platform does not give, or whose messages cannot be filed.
  scope :failing, -> { waiting.where(failures: 1..) }
  # Those the platform has shown to the key their shop has now. The others say
  # nothing of whose that key is.
  scope :shown_to_key, -> { joins(:connection).where("#{table_name}.shown_at >= inclamo_marketplace_connections.key_entered_at") }
  # Those with nothing here that would be missed or come back (#begun?). In a
  # question or review that is the mark of an erased text, or an answer of ours.
  scope :unbegun, lambda {
    begun = Inclamo::MarketplaceMessageKey.of_begun.where("inclamo_marketplace_message_keys.thread_id = #{table_name}.id")
    marked = Inclamo::MarketplacePublicText.marked.where("inclamo_marketplace_public_texts.thread_id = #{table_name}.id")
    where(conversation_id: nil).where.not(begun.arel.exists).where.not(marked.arel.exists)
  }

  # The buyer of these dialogs is erased: nothing here names him any more, and
  # what was written until now never comes back from the platform, filed or not.
  # A later message begins a new conversation. The conversations themselves may
  # be deleted some time later, so the dialogs leave them at once.
  def self.forget!(threads)
    transaction do
      threads.order(:id).lock.each do |thread|
        thread.update!(conversation_id: nil, buyer_id: nil, **SUBJECT.index_with(nil), read_marker: thread.seen_marker, failures: 0,
                       read_after: nil)
        thread.message_keys.create!(kind: 'skipped', reason: ERASED)
      end
    end
  end

  def waiting?
    seen_marker != read_marker
  end

  # A review of the shop itself, and of none of its products.
  def about_shop?
    kind == 'review' && subject_type.nil?
  end

  # What the dialog is about, as the adapters name it. A title may be longer
  # than what is kept of it; half an address is none, and half a number names
  # something else.
  def subject=(subject)
    fits = ->(text) { text.to_s.size <= MAX_STRING_COLUMN_LENGTH }
    kept = SUBJECT.index_with(nil)
    if fits.call(subject.id)
      kept = { subject_type: subject.type, subject_id: subject.id, subject_title: subject.title&.first(MAX_STRING_COLUMN_LENGTH),
               subject_url: (subject.url if fits.call(subject.url)) }
    end
    assign_attributes(kept)
  end

  def subject
    Inclamo::Marketplaces::Values::Subject.new(type: subject_type, id: subject_id, title: subject_title, url: subject_url) if subject_type
  end

  # Everything the platform had shown up to `marker` is filed. What it has
  # shown since stays to be read. `messages` are those of the reading the marker
  # has: what somebody else filed meanwhile is not among them.
  def read!(marker, closed: self.closed, messages: [])
    transaction do
      update!(read_marker: marker, closed: closed, failures: 0, read_after: nil)
      # rubocop:disable Rails/SkipsModelValidations
      message_keys.where(external_id: messages.map(&:external_id), counted: false).update_all(counted: true)
      # rubocop:enable Rails/SkipsModelValidations
    end
  end

  # Not read, or not all of it filed: another try later, while the other
  # dialogs go on.
  def put_off!
    update!(failures: failures + 1, read_after: Inclamo::Marketplaces::Pace.read_again_at(failures + 1))
  end

  def told!
    update_columns(untold: false) # rubocop:disable Rails/SkipsModelValidations
  end

  # Whether something of it was filed here, or erased: then it has no past to
  # show that is not known. One of which nothing could be filed yet has.
  def begun?
    message_keys.of_begun.exists?
  end

  # The time of the last message that was filed, or nil.
  def filed_until
    Message.where(id: message_keys.received.select(:chatwoot_message_id)).maximum(:created_at)
  end

  # From when on its messages are to be asked for, so that nothing is missed that
  # is not filed yet. A message that is being tried may be older than others
  # that are filed.
  def read_from
    filed_until = self.filed_until if conversation_id && message_keys.tried.none?
    from = filed_until - Inclamo::Marketplaces::Poll::OVERLAP if filed_until
    from ||= [created_at, last_message_at].compact.min - Inclamo::Marketplaces::Poll::PAST
    [from, erased_at].compact.max
  end

  # Those of these messages the platform has got since the marker the dialog was
  # last read up to: beside what is not filed yet, a reply of ours, and what was
  # read before a reply of the AI agent left. All of them, where it was never
  # read. None is what was written before the shop was connected.
  def news(messages)
    counted = message_keys.where(external_id: messages.map(&:external_id), counted: true).pluck(:external_id).to_set
    messages.reject { |one| counted.include?(one.external_id) || (one.written_at && one.written_at < connection.started_at) }
  end

  def news_among(messages)
    news(messages).size
  end

  # When the buyer was erased; nothing written before that is read again.
  def erased_at
    message_keys.skipped.where(reason: ERASED).maximum(:created_at)
  end
end
