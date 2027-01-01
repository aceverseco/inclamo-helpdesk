# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')

# From a reply nobody answered for to what the team is shown, as the jobs do it.
RSpec.describe Inclamo::Marketplaces::SettleJob do
  include_context 'with a dialog to answer'

  let(:both) { [Inclamo::Marketplaces::Settle, Inclamo::Marketplaces::Dispatch] }

  it 'finds the reply, each job queueing the next, and stops by itself' do
    sending.turns << Inclamo::Marketplaces::Error::Timeout.new
    message = leave(reply)

    looks = 0
    while (thread_id, at = queued(described_class).last)
      ActiveJob::Base.queue_adapter.enqueued_jobs.clear
      travel_to(at)
      described_class.perform_now(*thread_id)
      looks += 1
    end

    expect(looks).to eq(3)
    expect(message.reload).to be_failed
    expect(described_class.new.queue_name).to eq('medium')
  end

  it 'is made up for by the dispatcher, which hands out the lists whatever becomes of that' do
    both.each { |one| allow(one).to receive(one == Inclamo::Marketplaces::Settle ? :dispatch : :call) }
    Inclamo::Marketplaces::DispatchJob.perform_now
    expect(both.first).to have_received(:dispatch).once
    expect(both.last).to have_received(:call).once

    allow(both.first).to receive(:dispatch).and_raise(ActiveRecord::StatementInvalid)
    expect { Inclamo::Marketplaces::DispatchJob.perform_now }.to raise_error(ActiveRecord::StatementInvalid)
    expect(both.last).to have_received(:call).twice
  end

  it 'is not queued for a dialog of a platform this version does not know' do
    sending.turns << lost
    leave(reply)
    travel(5.minutes)
    shop.update_columns(platform: 'another') # rubocop:disable Rails/SkipsModelValidations
    ActiveJob::Base.queue_adapter.enqueued_jobs.clear

    Inclamo::Marketplaces::Settle.dispatch
    described_class.perform_now(thread.id)

    expect(queued(described_class)).to be_empty
  end
end
