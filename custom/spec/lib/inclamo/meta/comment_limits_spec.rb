# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/comment_agent_stubs')

RSpec.describe Inclamo::Meta::CommentLimits do
  let(:account) { create(:account) }
  let(:setup) { set_up_comments(create_page_inbox(account)) }
  let(:thread) { taken('1001_1').thread }
  let(:now) { Time.zone.local(2026, 12, 24, 12) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    travel_to(now)
  end

  def taken(id, post: MetaCommentStubs::POST, **)
    take_comments(setup, remote_comment(id, **), publication: comment_publication(setup, post))
    stored_comment(setup, id)
  end

  # A reply that the AI has sent by itself, or a person has approved.
  def sent(ago, comment: thread.comments.first, by: nil, **)
    action = comment.actions.create!(kind: 'reply', operation_id: SecureRandom.uuid, text: 'Yes', user: by, state: 'done', updated_at: ago.ago)
    ai_turn(comment, state: 'sent', action: action, **)
  end

  def limits(**parts)
    limited(parts) { described_class.current }
  end

  describe '.current' do
    it 'is nothing until every part is there and a number above zero' do
      expect(limited(nil) { described_class.current }).to be_nil
      wrong = [nil, 0, -1, 'many', '']
      described_class::PARTS.product(wrong).each { |part, value| expect(limits(part.to_sym => value)).to be_nil }
      expect(limits).to be_a(described_class)
    end

    it 'takes spaces, any order and words it does not know' do
      with_modified_env(described_class::VARIABLE => ' turns_day = 9, turns_hour=8,post_hour=1,account_hour=2,apart_seconds=3,more=1') do
        expect(described_class.current).to be_a(described_class)
      end
    end
  end

  describe '#wait_for' do
    it 'lets a reply go while there is a place' do
      sent(10.minutes)

      expect(limits(post_hour: 2, account_hour: 2).wait_for(thread)).to be_nil
    end

    it 'keeps two replies of the account apart, whatever they stand under' do
      sent(10.seconds, comment: taken('1002_1', post: '1002'))

      expect(limits(apart_seconds: 30).wait_for(thread)).to have_attributes(until: now + 20.seconds, post_only: nil)
    end

    it 'holds back the rest under one post, and lets another post go on' do
      sent(50.minutes)
      sent(20.minutes)
      other = taken('1002_1', post: '1002').thread

      expect(limits(post_hour: 2).wait_for(thread)).to have_attributes(until: now + 10.minutes, post_only: true)
      expect(limits(post_hour: 2).wait_for(other)).to be_nil
    end

    it 'holds back the whole account until enough of its replies are an hour old' do
      [50, 40, 30].each { |minutes| sent(minutes.minutes, comment: taken("1002_#{minutes}", post: '1002')) }

      expect(limits(account_hour: 2).wait_for(thread)).to have_attributes(until: now + 20.minutes, post_only: nil)
    end

    it 'counts a reply from the moment its place is taken, and one Meta said nothing about, but none that a person approved' do
      ai_turn(thread.comments.first, state: 'sending', due_at: 1.minute.ago)
      expect(limits(account_hour: 1).wait_for(thread)&.until).to eq(now + 59.minutes)

      thread.turns.sole.update!(state: 'unknown', due_at: nil, action: thread.comments.first.actions.create!(
        kind: 'reply', operation_id: 'a', text: 'Yes', state: 'unknown'
      ))
      expect(limits(account_hour: 1).wait_for(thread)&.until).to eq(now + 1.hour)

      Inclamo::MetaCommentAction.update_all(user_id: create(:user, account: account).id) # rubocop:disable Rails/SkipsModelValidations
      expect(limits(account_hour: 1).wait_for(thread)).to be_nil
    end

    it 'counts nothing of another account' do
      other = create(:account)
      foreign = set_up_comments(create_page_inbox(other, page_id: '100000000000002'))
      take_comments(foreign, remote_comment('2001_1'))
      sent(1.second, comment: stored_comment(foreign, '2001_1'))

      expect(limits(account_hour: 1).wait_for(thread)).to be_nil
    end
  end

  # An hour is what the other parts are of, and says nothing of this one.
  it 'keeps two replies apart for longer than an hour as well' do
    sent(90.minutes)

    expect(limits(apart_seconds: 7200).wait_for(thread)).to have_attributes(until: now + 30.minutes, problem: 'limit_reached', post_only: nil)
    expect(limits(apart_seconds: 7200, account_hour: 1, post_hour: 1).wait_for(thread)&.until).to eq(now + 30.minutes)
    expect(limits(apart_seconds: 5000, account_hour: 1, post_hour: 1).wait_for(thread)).to be_nil
  end

  it 'says how many questions may be asked now' do
    ai_turn(thread.comments.first, state: 'sent', created_at: 5.hours.ago)
    ai_turn(thread.comments.first, state: 'failed', created_at: 10.minutes.ago)

    expect(limits(turns_hour: 3, turns_day: 9).places_to_ask(account.id)).to eq(2)
    expect(limits(turns_hour: 9, turns_day: 3).places_to_ask(account.id)).to eq(1)
    expect(limits(turns_hour: 1, turns_day: 1).places_to_ask(account.id)).to eq(0)
  end

  describe '#asking_waits_until' do
    it 'counts the questions of an hour and of a day' do
      ai_turn(thread.comments.first, state: 'sent', created_at: 5.hours.ago)
      ai_turn(thread.comments.first, state: 'failed', created_at: 10.minutes.ago)

      expect(limits.asking_waits_until(account.id)).to be_nil
      expect(limits(turns_hour: 1).asking_waits_until(account.id)).to eq(now + 50.minutes)
      expect(limits(turns_day: 2).asking_waits_until(account.id)).to eq(now + 19.hours)
      expect(limits(turns_hour: 1).asking_waits_until(create(:account).id)).to be_nil
    end
  end

  describe '.alone' do
    self.use_transactional_tests = false

    def apart(account_id, order)
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.alone(account_id) do
            order << :in
            sleep 0.2
            order << :out
          end
        end
      end
    end

    it 'lets one at a time into an account, and nobody wait for another account' do
      order = Queue.new
      described_class.alone(1) { expect(apart(2, order).join(5)).to be_present }
      Array.new(3) { apart(1, order) }.each(&:join)

      expect(Array.new(order.size) { order.pop }).to eq(%i[in out] * 4)
    end
  end
end
