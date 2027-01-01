# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# The help center of its own that a website's account has, and the wish to have
# its site moved into articles there.
RSpec.describe Inclamo::SiteMove do
  include_context 'with app provisioning'
  include SitePages

  # An account as it was made before it got a help center.
  def account_from_before(**)
    create(:account, **).tap { |account| Inclamo::WebsiteAccount.create!(account: account, made_via: 'operator', language: 'en') }
  end

  describe 'the help center' do
    it 'is made with the account, closed, in its language and under its name' do
      account = account_with_site
      own = account.portals.sole

      expect(own).to have_attributes(archived: true, name: 'example.com', default_locale: 'en',
                                     slug: a_string_matching(/\Ahelp-#{account.id}-\h{8}\z/))
      expect(own.config).to include('allowed_locales' => ['en'])
      expect(move_of(account).portal).to eq(own)
    end

    it 'is found where there is one, and made once for an account from before' do
      account = account_from_before(locale: 'uk', name: 'Older')

      own = described_class.of(account).help_center

      expect(own).to have_attributes(account_id: account.id, archived: true, default_locale: 'uk', name: 'Older')
      expect { expect(described_class.of(account).help_center).to eq(own) }.not_to change(Portal, :count)
    end

    it 'is none that a person made' do
      account = account_from_before
      by_hand = create(:portal, account: account)

      expect(described_class.of(account).help_center).not_to eq(by_hand)
    end

    it 'is made anew after it was deleted, closed again' do
      account = account_with_site
      first = account.portals.sole
      first.update!(archived: false)
      first.destroy!

      second = described_class.of(account).help_center

      expect(second).to be_archived
      expect(second.slug).not_to eq(first.slug)
    end
  end

  describe 'the wish' do
    let(:now) { Time.utc(2027, 1, 15, 10, 0, 0) }
    let(:account) { account_from_before }
    let(:user) { create(:user, account: account, role: :administrator) }
    let(:move) { described_class.of(account) }

    def answered(move, time = now)
      move.update!(answered_at: time, outcome: 'read')
    end

    it 'is made with an account that has a site, by its person' do
      account = nil
      travel_to(now + 0.7.seconds) { account = account_with_site(email: 'sam@example.test') }

      expect(move_of(account)).to have_attributes(asked_at: now, asked_by: User.from_email('sam@example.test'), last_asked: [now], answered_at: nil)
      expect(move_of(account)).to be_waiting
    end

    it 'holds back the next for an hour while nobody answered it' do
      expect(move.ask(user, now)).to be_truthy
      expect(move.next_at(now + 1.minute)).to eq(now + 1.hour)
      expect(move.ask(user, now + 59.minutes)).to be(false)
      expect(move.asked_at).to eq(now)

      expect(move.ask(user, now + 1.hour)).to be_truthy
      expect(move.asked_at).to eq(now + 1.hour)
    end

    it 'may be made three times in a day' do
      3.times do |number|
        expect(move.ask(user, now + number.hours)).to be_truthy
        answered(move, now + number.hours)
      end

      expect(move.next_at(now + 3.hours)).to eq(now + 24.hours)
      expect(move.ask(user, now + 24.hours - 1.second)).to be(false)
      expect(move).not_to be_waiting
      expect(move.ask(user, now + 24.hours)).to be_truthy
      answered(move, now + 24.hours)
      expect(move.next_at(now + 24.hours)).to eq(now + 25.hours)
    end

    it 'stays when the user who made it is deleted' do
      move.ask(user, now)
      user.destroy!

      expect(move.reload).to have_attributes(asked_at: now, asked_by_id: nil)
    end
  end

  # Nothing of it holds an account back or outlives it.
  it 'goes with the account, and so does what is known of the articles' do
    account = account_with_site
    move_site(account, [page('/a')])
    expect([described_class, Inclamo::SiteArticle].map(&:count)).to eq([1, 1])

    DeleteObjectJob.perform_now(account)

    expect(Account.exists?(account.id)).to be(false)
    expect([described_class, Inclamo::SiteArticle].map(&:count)).to eq([0, 0])
  end
end
