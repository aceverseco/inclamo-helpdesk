# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/at_once')
require Rails.root.join('custom/spec/support/meta_turn_stubs')

RSpec.describe Inclamo::Meta::ThreadOwnership do
  let(:account) { create(:account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }
  let(:oleh) { create(:user, account: account) }
  let(:iryna) { create(:user, account: account) }
  let(:question) { taken('1001_1') }
  let(:thread) { question.thread }
  let(:theirs) { { owner: 'person', assignee: oleh } }

  before { connect_ai_agent(account, []) }

  def taken(id, **)
    take_comments(setup, remote_comment(id, **))
    stored_comment(setup, id)
  end

  it 'goes from the AI to a person, to a colleague and back, each change raising the revision' do
    expect(described_class.take(thread, oleh)).to be(true)
    expect(thread.reload).to have_attributes(**theirs, owner_revision: 1)

    described_class.take(thread, iryna)
    expect(thread.reload).to have_attributes(owner: 'person', assignee: iryna, owner_revision: 2)

    expect(described_class.return_to_ai(thread)).to be(true)
    expect(thread.reload).to have_attributes(owner: 'ai', assignee: nil, owner_revision: 3)
  end

  it 'knows since when it is whose' do
    [-> { described_class.take(thread, oleh) }, -> { described_class.return_to_ai(thread) }].each_with_index do |change, index|
      travel_to(Time.zone.local(2026, 12, 24, 12 + index)) { change.call }
      expect(thread.reload.owned_since).to eq(Time.zone.local(2026, 12, 24, 12 + index))
    end
  end

  it 'changes nothing for whoever has it already' do
    described_class.take(thread, oleh)
    expect(described_class.take(thread, oleh)).to be(false)
    expect(thread.reload.owner_revision).to eq(1)

    described_class.return_to_ai(thread)
    expect(described_class.return_to_ai(thread)).to be(false)
    expect(thread.reload.owner_revision).to eq(2)
  end

  it 'hands the AI’s thread to the team with the reason, which a later owner does not inherit' do
    described_class.hand_over(thread, reason: 'complaint', urgent: true)
    expect(thread.reload).to have_attributes(owner: 'team', assignee: nil, handoff_reason: 'complaint', urgent: true, owner_revision: 1)

    described_class.take(thread, oleh)
    expect(thread.reload).to have_attributes(**theirs, handoff_reason: nil, urgent: false)
  end

  it 'does not hand on what a person has taken meanwhile' do
    described_class.take(thread, oleh)

    expect(described_class.hand_over(thread, reason: 'complaint', urgent: true)).to be(false)
    expect(thread.reload).to have_attributes(**theirs, handoff_reason: nil, urgent: false, owner_revision: 1)
  end

  it 'ends what the AI has not sent, and leaves to Meta what is there already' do
    endings = %w[asked draft waiting sending].index_with do |state|
      turn = ai_turn(question, state: state, due_at: 1.minute.from_now)
      described_class.take(thread, oleh)
      described_class.return_to_ai(thread)
      ending(turn).tap { turn.finish('sent') }
    end

    expect(endings).to eq('asked' => %w[cancelled taken_over], 'draft' => %w[cancelled taken_over], 'waiting' => %w[cancelled taken_over],
                          'sending' => ['sending', nil])
  end

  it 'says of a turn the reason the team was given' do
    turn = ai_turn(question, state: 'asked')
    described_class.hand_over(thread, reason: 'not_answered')

    expect(ending(turn)).to eq(%w[cancelled not_answered])
  end

  describe 'at the same moment' do
    self.use_transactional_tests = false

    after { remove_account(account, oleh, iryna) }

    it 'goes to one after the other, and nobody\'s change is lost' do
      both = Array.new(2) { Inclamo::MetaCommentThread.find(thread.id) }

      expect(one_held(both.first, :owner, -> { described_class.take(both.first, oleh) }, -> { described_class.take(both.last, iryna) }))
        .to eq([true, true, true])
      expect(thread.reload).to have_attributes(owner: 'person', assignee: iryna, owner_revision: 2)
    end
  end

  # Meta names the author of a comment only now: two threads become one.
  describe 'when a comment goes to its author' do
    let(:unnamed) { taken('1001_2', by: nil) }

    it 'takes the owner along, and ends what the AI was about to say in either' do
      turns = [ai_turn(question), ai_turn(unnamed)]
      described_class.hand_over(unnamed.thread, reason: 'complaint', urgent: true)
      later = ai_turn(question.reload.tap { turns.first.finish('rejected') })

      taken('1001_2')

      expect(unnamed.reload.thread).to eq(thread)
      expect(thread.reload).to have_attributes(owner: 'team', handoff_reason: 'complaint', urgent: true)
      expect(ending(later)).to eq(%w[stale thread_merged])
      expect(turns.last.reload).to have_attributes(thread: thread, state: 'cancelled')
    end

    it 'leaves the author with whoever has them already' do
      described_class.take(thread, oleh)
      described_class.hand_over(unnamed.thread, reason: 'complaint')

      taken('1001_2')

      expect(thread.reload).to have_attributes(**theirs, handoff_reason: nil)
    end
  end
end
