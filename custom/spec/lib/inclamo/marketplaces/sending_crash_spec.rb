# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')
require Rails.root.join('custom/spec/support/stop_anywhere')

# Wherever the process stops while a reply leaves, or while somebody finds out
# what became of it, the platform has every part once and in its order in the
# end, and the message says the truth meanwhile.
RSpec.describe Inclamo::Marketplaces::Sending do
  include StopAnywhere

  include_context 'with a dialog to answer'

  let(:traced) do
    parts = { Inclamo::Marketplaces::SendService => :perform_reply, Inclamo::Marketplaces::Settle => :decide,
              described_class::Courier => :call, described_class::Parts => :lay_out!, described_class::Outcome => :known!,
              described_class::OwnReplies => :read_back!, described_class::Look => :for_parts, described_class::Shop => :ask,
              described_class::Turn => :begin! }
    parts.flat_map { |part, one| methods_beside(part, one) } +
      [Inclamo::Marketplaces::Settle.method(:call), described_class::Promise.method(:kept!)]
  end
  let(:whole) { ['First sentence.', 'Second sentence.', 'Third sentence.'] }
  let(:message) { reply(whole.join(' ')) }

  before do
    rules_of_the_market(split: true, text_limit: 20)
    allow(test_market).to receive(:requests_per_minute).and_return(1_000_000)
    message
  end

  # The one of this world, and not of the one before.
  def sending
    test_market.sending
  end

  # The second part gets no answer.
  def begin_to_leave
    sending.turns.push(nil, lost, nil)
    SendReplyJob.perform_now(message.id)
    travel(15.seconds)
    Inclamo::Marketplaces::Settle.call(thread.id)
  end

  # What the platform has goes back with the database.
  def in_a_world_of_its_own
    held = Marshal.dump(test_market.dialogs)
    super
  ensure
    test_market.instance_variable_set(:@dialogs, Marshal.load(held)) # rubocop:disable Security/MarshalLoad
    test_market.instance_variable_set(:@sending, Inclamo::Marketplaces::TestSending.new(test_market.dialogs))
    travel_to(@began_at)
  end

  # What Settle, the dispatcher and the team do after that. The job of the reply
  # does not come again by itself.
  def recover
    4.times do
      settle(message)
      dispatch_after(6.minutes) unless message.source_id || message.failed?
      next if message.reload.source_id

      expect(message).to be_failed
      expect(message.external_error).to be_present
      retry!(message)
    end
  end

  parts = 4
  parts.times do |part|
    it "sends nothing twice and loses nothing wherever it stops, part #{part + 1}" do
      @began_at = Time.current
      steps = nil
      in_a_world_of_its_own { steps = up_to { begin_to_leave } }
      stops = (stops(steps, last: false) + stops(steps, last: true)).uniq.sort
      expect(stops.size).to be > 100

      stops.each_slice(parts).filter_map { |slice| slice[part] }.each do |stop|
        in_a_world_of_its_own do
          up_to(stop) { begin_to_leave }
          sending.turns.clear
          recover

          where = "stopped before #{steps[stop - 1]}, step #{stop}"
          expect(arrived).to eq(whole), where
          expect(message.reload).to have_attributes(status: 'sent', external_error: nil, source_id: 'm4'), where
        end
      end
    end
  end
end
