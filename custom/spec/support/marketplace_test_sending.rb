# frozen_string_literal: true

# How the specs' own marketplace (Inclamo::Marketplaces::TestAdapter) takes a
# reply: it writes it into its dialogs, so that what was sent is read back as on
# a real platform.
class Inclamo::Marketplaces::TestSending
  Values = Inclamo::Marketplaces::Values

  # names    how a sent message is called: :same in the answer as in the dialog,
  #          :none in the answer, or :other, a name the dialog does not show;
  # author   who wrote it, as the dialog shows it;
  # clock    how far the platform's clock is from ours;
  # shows    what the platform makes of a text: ->(text) { text }.
  attr_accessor :names, :author, :clock, :shows
  # What becomes of the next deliveries, in turn: nil when nothing is special,
  #   an Error        nothing arrives, and it is raised;
  #   [:lost, error]  the message arrives, and the error is raised;
  #   a Hash          the message arrives with this `state` and `reason`;
  #   a Proc          the message arrives, and this happens before the answer.
  attr_reader :turns
  # [[dialog, what was sent]] of all that arrived, in its order.
  attr_reader :arrived

  def initialize(dialogs)
    @dialogs = dialogs
    @names = :same
    @author = :shop
    @clock = 0
    @shows = ->(text) { text }
    @turns = []
    @arrived = []
  end

  def take(dialog, unit)
    turn = @turns.shift
    raise turn if turn.is_a?(StandardError)

    id = write(dialog, unit, turn.is_a?(Hash) ? turn : {})
    turn.call(id) if turn.is_a?(Proc)
    raise turn.last if turn.is_a?(Array)

    turn = {} unless turn.is_a?(Hash)
    Values::Delivery.new(external_id: { same: id, none: nil, other: "sent-#{id}" }.fetch(@names), state: turn.fetch(:state, :accepted),
                         reason: turn[:reason])
  end

  private

  def write(dialog, unit, turn)
    @arrived << [dialog, unit.text || unit.files.map(&:name)]
    files = unit.files.map { |file| Values::RemoteFile.new(name: file.name, content_type: file.content_type, size: file.size, ref: file.name) }
    unit.files.each { |file| file.open { |io| @dialogs.files[file.name] = io.read } }
    @dialogs.write(dialog, unit.text && @shows.call(unit.text), author: @author, at: Time.current + @clock, files: files,
                                                                delivery: turn[:state], reason: turn[:reason])
  end

  # What it adds to the adapter: a message for each part of the text, then one
  # for each file.
  module Delivering
    def plan(reply)
      unit = Inclamo::Marketplaces::Values::Unit
      Inclamo::Marketplaces::Text.split(reply.text.to_s, self.class.rules.text_limit).map { |text| unit.new(kind: :text, text: text, files: []) } +
        reply.files.map { |file| unit.new(kind: :files, text: nil, files: [file]) }
    end

    def deliver(thread, unit)
      asked(:deliver, thread.external_id)
      self.class.sending.take(thread.external_id, unit)
    end
  end
end

# A buyer's question in dialog '101:7' of a shop on the test marketplace, in a
# conversation of the team, and replies to it. Every person and word is made up.
RSpec.shared_context 'with a dialog to answer' do
  include_context 'with dialogs filed'

  let(:person) { create(:user, account: account) }
  let(:sending) { test_market.sending }
  let(:thread) { dialog('101:7') }
  let(:asked_at) { 1.minute.ago }

  before do
    market.write('101:7', 'Is it in stock?', at: asked_at)
    poll
    travel(10.seconds)
    test_market.calls.clear
  end

  # A reply as Chatwoot stores it; nothing leaves until `leave`.
  def reply(text = 'Yes, it is', sender: person, **)
    Message.create!(account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, content: text, sender: sender, **)
  end

  def leave(message)
    heard { SendReplyJob.perform_now(message.id) }
    message.reload
  end

  # With what Chatwoot's listeners do about it.
  def heard(&)
    perform_enqueued_jobs(only: EventDispatcherJob, &)
  end

  # Retry, as the page asks for it.
  def retry!(message)
    press_retry(message)
    leave(message)
  end

  # What Chatwoot's request does before it queues the job.
  def press_retry(message)
    Inclamo::ExternalChannels.reply_written!(message)
    message.with_lock { Messages::StatusUpdateService.new(message, 'sent').perform }
  end

  # The looks that are due from now on, each at its time, or at the dispatcher's
  # next when that is over; what the block does comes after each.
  def settle(message = nil)
    while (at = thread.message_keys.where.not(kind: 'promised').minimum(:check_at))
      travel_to(at.future? ? at : 30.seconds.from_now)
      heard { Inclamo::Marketplaces::Settle.call(thread.id) }
      yield if block_given?
    end
    message&.reload
  end

  # What the dispatcher finds after `time`, with nobody else at work.
  def dispatch_after(time)
    travel(time)
    heard { perform_enqueued_jobs(only: Inclamo::Marketplaces::SettleJob) { Inclamo::Marketplaces::Settle.dispatch } }
  end

  # [part, kind, attempts] of a reply's keys, the first part first.
  def keys_of(message)
    Inclamo::MarketplaceMessageKey.parts_of(message.id).pluck(:part, :kind, :attempts)
  end

  # The texts of ours the platform has, in their order.
  def arrived
    sending.arrived.map(&:last)
  end

  def lost(error = Inclamo::Marketplaces::Error::Timeout.new('test did not answer'))
    [:lost, error]
  end

  # The rules of the test marketplace with other ones laid over them.
  def rules_of_the_market(**)
    changed = test_market.rules.with(**)
    allow(test_market).to receive(:rules).and_return(changed)
  end

  # With Sidekiq's queue and sets as they are in use, and empty again after it.
  def with_sidekiq(&)
    take_from_sidekiq
    Sidekiq::Testing.disable!(&)
  ensure
    take_from_sidekiq
  end

  # As Chatwoot does it with a reply that has files. A job that failed is in the
  # other set, "retry", in the same words.
  def put_off(message, set:, at: 2.seconds.from_now)
    sidekiq.enqueue_at(SendReplyJob.new(message.id), at.to_f)
    Sidekiq.redis { |redis| redis.call('RENAME', 'schedule', set) } unless set == 'schedule'
  end

  def put_in_queue(message)
    sidekiq.enqueue(SendReplyJob.new(message.id))
  end

  def take_from_sidekiq
    Sidekiq.redis { |redis| redis.call('DEL', 'schedule', 'retry', 'queue:high') }
  end

  def sidekiq
    ActiveJob::QueueAdapters::SidekiqAdapter.new
  end

  # The jobs of a class that wait, as [arguments, when].
  def queued(job)
    ActiveJob::Base.queue_adapter.enqueued_jobs.select { |one| one['job_class'] == job.name }
                   .map { |one| [ActiveJob::Arguments.deserialize(one['arguments']), one[:at] && Time.zone.at(one[:at])] }
  end
end
