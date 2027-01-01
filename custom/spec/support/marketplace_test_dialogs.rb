# frozen_string_literal: true

# The dialogs of the specs' own marketplace (Inclamo::Marketplaces::TestAdapter)
# and how it reads them. `write` is somebody writing there; the number of the
# change is the dialog's marker, and a list goes on from the last one it showed.
class Inclamo::Marketplaces::TestDialogs
  Values = Inclamo::Marketplaces::Values
  Dialog = Struct.new(:id, :feed, :buyer, :subject, :closed, :messages, :changed)

  # failures   what a call raises: { [:list, 'orders'] => error, [:read, '101:7'] => error, :file => error }
  # meanwhile  what happens while a call is on its way, once: { [:list, 'orders'] => -> { ... } }
  # in_lists   whether a list brings the new messages along
  # short      whether a dialog shows less than there is (Reading#short)
  attr_accessor :page_size, :in_lists, :short
  attr_reader :failures, :meanwhile, :files

  def initialize
    @dialogs = {}
    @changes = 0
    @page_size = 100
    @in_lists = false
    @short = false
    @failures = {}
    @meanwhile = {}
    @files = {}
  end

  # Answers the id of the message.
  def write(id, text = 'Good day', author: :buyer, at: Time.current, feed: 'orders', subject: nil, **more)
    dialog = @dialogs[id] ||= Dialog.new(id: id, feed: feed, messages: [], closed: false,
                                         buyer: Values::Buyer.new(key: "buyer-#{id}", name: 'Pat Example', phone: '+15005550101', attributes: {}))
    dialog.subject = subject if subject
    dialog.changed = @changes += 1
    dialog.messages << [@changes, message(at, author: author, text: text, subject: subject, **more)]
    dialog.messages.last.last.external_id
  end

  def buyer_of(id)
    @dialogs.fetch(id).buyer
  end

  # Whom the platform names in a dialog from now on.
  def set_buyer(id, buyer)
    @dialogs.fetch(id).buyer = buyer
  end

  # The platform shows a message otherwise than before.
  def mend(message_id, **)
    @dialogs.each_value do |dialog|
      dialog.messages.each { |entry| entry[1] = entry[1].with(unreadable: false, **) if entry[1].external_id == message_id }
    end
  end

  # Somebody corrects a message there: its dialog changed with it.
  def correct(message_id, text, at: Time.current)
    dialog = @dialogs.each_value.find { |one| one.messages.any? { |_change, message| message.external_id == message_id } }
    entry = dialog.messages.find { |_change, message| message.external_id == message_id }
    dialog.changed = entry[0] = @changes += 1
    entry[1] = entry[1].with(text: text, edited_at: at)
  end

  def close(id)
    @dialogs.fetch(id).tap { |dialog| dialog.closed = true }.changed = @changes += 1
  end

  def texts
    @dialogs.values.flat_map { |dialog| dialog.messages.map { |_change, one| one.text } }
  end

  def page(feed, cursor)
    after = cursor.to_i
    shown = @dialogs.values.select { |dialog| dialog.feed == feed && dialog.changed > after }.sort_by(&:changed)
    first = shown.first(@page_size)
    Values::Page.new(threads: first.map { |dialog| summary(dialog, after) }, cursor: (first.last&.changed || after).to_s,
                     complete: first.size == shown.size)
  end

  def reading(id, since)
    dialog = @dialogs.fetch(id) { raise Inclamo::Marketplaces::Error::NotFound, 'test answered 404' }
    Values::Reading.new(messages: ordered(dialog).select { |one| one.written_at >= since }, closed: dialog.closed, buyer: dialog.buyer,
                        short: @short)
  end

  def happens(call)
    @meanwhile.delete(call)&.call
    @failures[call] || @failures[call.first]
  end

  private

  def message(time, **)
    Values::RemoteMessage.new(external_id: "m#{@changes}", label: nil, files: [], written_at: time, edited_at: nil, delivery: nil, reason: nil, **)
  end

  def summary(dialog, after)
    Values::ThreadSummary.new(site: '', kind: 'chat', external_id: dialog.id, marker: dialog.changed.to_s, buyer: dialog.buyer,
                              last_message_at: ordered(dialog).last.written_at, subject: dialog.subject, account_id: nil,
                              messages: (ordered(dialog, after) if @in_lists))
  end

  def ordered(dialog, after = 0)
    dialog.messages.select { |change, _one| change > after }.map(&:last).sort_by(&:written_at)
  end

  # What it adds to the adapter.
  module Reading
    def list(feed, cursor:)
      asked(:list, feed.key, cursor)
      self.class.dialogs.page(feed.key, cursor)
    end

    def read(thread, since:)
      asked(:read, thread.external_id, since)
      self.class.dialogs.reading(thread.external_id, since)
    end

    def open_file(remote_file)
      asked(:file, remote_file.ref)
      content = self.class.dialogs.files.fetch(remote_file.ref) { raise Inclamo::Marketplaces::Error::NotFound, 'test answered 404' }
      yield StringIO.new(content)
    end

    private

    # Counted and remembered as Adapter#request does it.
    def asked(*call)
      budget.spend!
      self.class.calls << call
      failure = self.class.dialogs.happens(call.first(2)) || self.class.failure
      raise budget.heed(failure) if failure
    end
  end
end
