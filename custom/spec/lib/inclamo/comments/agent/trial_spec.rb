# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/connected_comments')

# The counts by which the AI agent's work in a store's comments is judged.
RSpec.describe Inclamo::Comments::Agent::Trial do
  include_context 'with a comment on a connected Page'

  let(:now) { Time.zone.local(2026, 12, 20, 10) }

  # A comment that came at `now`, with its turn and what the agent proposed so long after.
  def came(turn: { state: 'finished', result: 'resolved' }, after: nil, **proposal)
    one = create(:inclamo_comment, thread: thread, first_read_at: now)
    create(:inclamo_comment_turn, comment: one, begun_at: now, **turn)
    travel_to(now + after) { create(:inclamo_comment_proposal, comment: one, **proposal) } if after
    one
  end

  def hidden_by_agent
    one = came(after: 1.minute, action: 'hide', category: 'spam', state: 'done')
    one.proposals.sole.update!(comment_action: create(:inclamo_comment_action, comment: one, outcome: 'done'))
    one.tap(&:hidden!)
  end

  it 'counts what was acted on in time, what was hidden and what the team showed again' do
    came(after: 2.minutes)
    came(after: 6.minutes, action: 'like', state: 'done')
    came(after: 1.minute, state: 'refused', reason: 'team_only')
    came(turn: { state: 'passed', result: 'turns_hour' })
    hidden_by_agent
    here, in_the_app, again = Array.new(3) { hidden_by_agent }
    create(:inclamo_comment_action, comment: here, kind: 'show', outcome: 'done', user: agent)
    here.visible!
    in_the_app.visible!
    # Shown and hidden once more by a person.
    create(:inclamo_comment_action, comment: again, kind: 'show', outcome: 'done', user: agent)

    expect(described_class.report(account.id)).to eq(
      comments: { counted: 8, needed: 100, in_time: 5, late: 1, left: 1, passed: 1, share: 62.5 },
      hidden: { counted: 4, needed: 50, brought_back: 3, share: 75.0 }, turns: 7
    )
  end

  it 'takes the first ones only, and has no share of nothing' do
    stub_const("#{described_class}::COMMENTS", 1)
    came(after: 2.minutes)
    travel_to(now + 1.hour) { create(:inclamo_comment_turn, comment: create(:inclamo_comment, thread: thread)) }

    expect(described_class.report(account.id)).to include(comments: include(counted: 1, in_time: 1, share: 100.0), hidden: include(counted: 0, share: nil))
  end

  it 'is printed by a task, without a word of a comment' do
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    load Rails.root.join('custom/lib/tasks/inclamo_comments.rake') unless Rake::Task.task_defined?('inclamo:comments:agent_report')
    came(after: 2.minutes)

    expect { Rake::Task['inclamo:comments:agent_report'].execute(Rake::TaskArguments.new([:account_id], [account.id])) }
      .to output(/acted on within 5 minutes of their arrival: 1 \(100\.0 %\).*Turns of the agent so far: 1/m).to_stdout
  end
end
