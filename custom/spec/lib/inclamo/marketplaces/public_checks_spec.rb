# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/rozetka_public')

# What became of an answer everybody reads, as time goes by.
RSpec.describe Inclamo::Marketplaces::PublicChecks do
  include_context 'with public texts on Rozetka'
  include ActiveJob::TestHelper

  let(:entry) { public_entry('item-comment:1') }
  let(:answer) { entry.public_texts.where.not(operation_id: nil).sole }

  before do
    item_comments << item_comment(1, 'Is it warm?', now - 1.hour)
    reading
    public_searches.clear
  end

  def give(text = 'Yes, it is.')
    Inclamo::Marketplaces::PublicAnswers.new(entry, user: nil).give(text, operation_id: 'press-1', seen: seen_of('item-comment:1'))
    public_searches.clear
  end

  # Rozetka takes the answer, and nobody hears of it.
  def give_unheard(arrives: true)
    stub_request(:post, RozetkaPublic::ANSWER).to_return do |request|
      take_comment(JSON.parse(request.body)) if arrives
      raise Errno::ECONNRESET
    end
    give
  end

  # Runs the looks that are due until that time.
  def until_after(time)
    while (at = entry.public_texts.minimum(:check_at)) && at <= now + time
      travel_to(at)
      described_class.call(entry.id)
    end
    travel_to(now + time)
  end

  def decide(status)
    item_comments.first[:children].first[:status] = status
  end

  it 'looks 1, 5, 20 and 75 minutes after the answer, then after 3, 12, 24 and 72 hours, each time for this entry alone' do
    give
    times = []
    while (at = answer.reload.check_at)
      travel_to(at)
      described_class.call(entry.id)
      times << ((at - now) / 60).round
    end

    expect(times).to eq([1, 5, 20, 75, 180, 720, 1440, 4320])
    expect(answer).to have_attributes(state: 'in_review', checks: 8)
    expect(public_searches).to eq([[:questions, { 'sort' => '-created', 'expand' => 'children,attachments', 'commentId' => '1' }]] * 8)
  end

  it 'shows an answer as published, and looks no more' do
    give
    expect(answer.state).to eq('in_review')
    decide('active')

    until_after(1.minute)

    expect(answer.reload).to have_attributes(state: 'published', check_at: nil, checks: 1)
  end

  it 'shows a blocked one, after which the question waits again' do
    give
    decide('locked_by_word')

    until_after(1.minute)

    expect(answer.reload).to have_attributes(state: 'blocked', check_at: nil)
    expect(Inclamo::Marketplaces::PublicEntries.new(account.id, account.inboxes).page(waiting: true).rows).to eq([entry])
  end

  it 'takes one that has vanished for blocked, but only when the list has had its time and lacks it twice' do
    give
    item_comments.first[:children].clear

    until_after(20.minutes)
    expect(answer.reload).to have_attributes(state: 'in_review', reason: 'unlisted')
    until_after(75.minutes)
    expect(answer.reload).to have_attributes(state: 'in_review', reason: 'missed')
    until_after(3.hours)
    expect(answer.reload).to have_attributes(state: 'blocked', reason: 'gone', check_at: nil)
  end

  it 'finds an answer nobody confirmed, by its words, and follows it as any other' do
    give_unheard
    expect(answer).to have_attributes(state: 'unknown', external_id: nil)

    until_after(1.minute)
    expect(answer.reload).to have_attributes(state: 'in_review', external_id: '9001')
    decide('active')
    until_after(5.minutes)

    expect(answer.reload.state).to eq('published')
    expect(entry.public_texts.count).to eq(2)
    expect(a_request(:post, RozetkaPublic::ANSWER)).to have_been_made.once
  end

  it 'says that an answer did not arrive only when the list has been renewed without it' do
    give_unheard(arrives: false)

    until_after(20.minutes)
    expect(answer.reload.state).to eq('unknown')
    until_after(75.minutes)

    expect(answer.reload).to have_attributes(state: 'refused', reason: 'not_arrived', check_at: nil)
    expect(Inclamo::Marketplaces::PublicStanding.new(entry.reload, entry.public_texts.in_order.to_a).refusal).to be_nil
  end

  it 'says that the entry itself is gone where Rozetka does not show it any more' do
    give_unheard(arrives: false)
    item_comments.clear

    until_after(75.minutes)

    expect(answer.reload).to have_attributes(state: 'refused', reason: 'gone')
  end

  it 'counts no look that failed, and tries again in five minutes' do
    give
    stub_request(:get, RozetkaPublic::QUESTIONS).with(query: hash_including({})).to_timeout

    until_after(1.minute)

    expect(answer.reload).to have_attributes(state: 'in_review', checks: 0, check_at: now + 6.minutes)
    expect(shop.reload).to be_connected
  end

  it 'stops the shop when Rozetka refuses its key' do
    give
    stub_rozetka(rozetka_answer(:wrong_key))

    until_after(1.minute)

    expect(shop.reload).not_to be_connected
  end

  it 'has the ordinary reading decide it too, and leaves nothing to look for' do
    give
    decide('active')
    travel(30.seconds)

    reading

    expect(answer.reload).to have_attributes(state: 'published', check_at: nil)
  end

  it 'queues the first look with the answer, and makes up for one that was lost' do
    expect { give }.to have_enqueued_job(Inclamo::Marketplaces::PublicCheckJob).with(entry.id).at(now + 1.minute)

    travel(70.seconds)
    expect { described_class.dispatch }.not_to have_enqueued_job(Inclamo::Marketplaces::PublicCheckJob)
    travel(11.seconds)
    expect { Inclamo::Marketplaces::DispatchJob.perform_now }.to have_enqueued_job(Inclamo::Marketplaces::PublicCheckJob).with(entry.id)
  end

  it 'looks for nothing where the operator has switched public texts off, or the shop is stopped' do
    give
    travel(2.minutes)

    with_modified_env(INCLAMO_MARKETPLACE_PUBLIC: '') do
      expect { described_class.dispatch }.not_to have_enqueued_job
      described_class.call(entry.id)
    end
    shop.refuse!
    expect { described_class.dispatch }.not_to have_enqueued_job
    described_class.call(entry.id)

    expect(public_searches).to be_empty
    expect(answer.reload.checks).to eq(0)
  end
end
