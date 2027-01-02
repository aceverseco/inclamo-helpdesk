# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/site_pages')

# What the page of the AI agent shows of an account of a website (capability
# website-account-agent-connection).
RSpec.describe Inclamo::WebsiteAgentPage do
  include AiServiceStubs
  include SitePages

  let(:start) { Time.utc(2027, 1, 15, 10) }
  let(:account) { account_with_site }
  let(:person) { account.administrators.first }
  let(:own) { move_of(account).portal }
  let(:chat) { account.inboxes.first }

  before { travel_to(start) }
  after { travel_back }

  def facts(state = nil, connect_asked_at: nil, **app)
    app[:agent] = { state: state, until: nil } if state
    described_class.new(account.reload, app: app, connect_asked_at: connect_asked_at).facts
  end

  def article(title, portal: own, **)
    create(:article, account: account, portal: portal, author: person, title: title, **)
  end

  def connected(inboxes = [chat])
    connect_ai_agent(account, inboxes)
  end

  def named(title, portal: own)
    { id: Article.find_by!(title: title).id, title: title, portal: portal.slug, locale: 'en' }
  end

  describe 'why the agent answers or is silent' do
    it 'is first that the app does not serve the account, whatever else is true' do
      expect(facts('off')[:status]).to eq('off')
      article('Delivery')
      connected.disconnected!
      expect(facts('off')[:status]).to eq('off')
    end

    it 'is then what stops it here, in its order, whatever the app says' do
      record = connected([])
      record.update!(state: 'disconnected', disconnected_at: start)
      steps = [nil, 'paused', 'starting', 'answers']

      expect(steps.map { |state| facts(state)[:status] }.uniq).to eq(['disconnected'])
      article('Delivery')
      expect(steps.map { |state| facts(state)[:status] }.uniq).to eq(['disconnected'])
      record.connected!
      expect(steps.map { |state| facts(state)[:status] }.uniq).to eq(['in_no_chat'])
      chat.destroy!
      expect(steps.map { |state| facts(state)[:status] }.uniq).to eq(['no_chat'])
    end

    it 'is then that the AI service takes no messages, and last the app\'s side' do
      article('Delivery')
      record = connected

      expect([nil, 'answers', 'starting', 'paused'].map { |state| facts(state)[:status] }).to eq(%w[answers answers starting paused])
      record.failing!
      expect([nil, 'answers', 'starting', 'paused'].map { |state| facts(state)[:status] }.uniq).to eq(['failing'])
    end

    it 'of one that was never connected is that the app is at it, or nothing while the app says nothing' do
      article('Delivery')

      expect([nil, 'answers', 'starting', 'paused'].map { |state| facts(state)[:status] }).to eq([nil, 'starting', 'starting', 'paused'])
    end

    it 'of one that is to be connected again is that the app is at it, unless it was disconnected since' do
      article('Delivery')
      connected.update!(state: 'disconnected', disconnected_at: start)

      expect(facts('answers', connect_asked_at: start + 1.minute)[:status]).to eq('starting')
      expect(facts('answers', connect_asked_at: start - 1.minute)[:status]).to eq('disconnected')
      account.articles.sole.draft!
      expect(facts('answers', connect_asked_at: start + 1.minute)[:status]).to eq('no_article')
    end

    it 'is that there is no article while the agent is connected without one' do
      connected

      expect([nil, 'paused', 'starting', 'answers'].map { |state| facts(state)[:status] }.uniq).to eq(['no_article'])
    end

    it 'comes with the moment the app goes on, whose limit it waits for and what is used of the month, as the app says them' do
      allowance = { tickets: { used: 50, of: 50 }, voice_minutes: { used: 7, of: 30 } }
      paused = { state: 'paused', until: '2027-02-01T00:00:00Z' }
      expect(facts(agent: { **paused, paused_by: 'account' }, allowance: allowance))
        .to include(paused_until: '2027-02-01T00:00:00Z', paused_by: 'account', allowance: allowance)
      # An answer that was kept before the limit was named.
      expect(facts(agent: paused)).to include(paused_until: '2027-02-01T00:00:00Z', paused_by: nil)
      expect(facts).to include(paused_until: nil, paused_by: nil, allowance: nil)
    end
  end

  describe 'the articles' do
    it 'are counted: those the agent has, the drafts and the unpublished changes, and those there is no room for are named' do
      article('Terms', content: 'a' * 19_990)
      travel(1.second)
      article('Prices', content: 'b' * 19_990)
      travel(1.second)
      article('Delivery', draft_title: 'Delivery and returns')
      travel(1.second)
      article('Hours', draft_content: 'Ten to five.')
      article('Draft', status: :draft)
      article('Put away', status: :archived)
      create(:article, title: 'Of another account')

      expect(facts[:articles]).to eq(used: 3, drafts: 1, changed: 2, left_out: [named('Terms')])
    end

    it 'are none of an account with drafts alone' do
      3.times { |number| article("Draft #{number}", status: :draft) }

      expect(facts).to include(status: 'no_article', articles: { used: 0, drafts: 3, changed: 0, left_out: [] })
    end
  end

  describe 'the site' do
    it 'is the host of the oldest website chat, in people\'s letters, and none without an address that reads' do
      { 'https://www.example.com/shop' => 'www.example.com', 'пекарня.укр' => 'пекарня.укр', 'http://example.com' => nil, 'our shop' => nil }
        .each do |address, host|
          chat.channel.update!(website_url: address)
          expect(facts[:site]).to eq(host)
        end
      chat.destroy!
      expect(facts[:site]).to be_nil
    end
  end

  describe 'the move' do
    it 'is none of an account nobody asked for' do
      made_before = create(:account)
      Inclamo::WebsiteAccount.create!(account: made_before, made_via: 'operator', language: 'en')
      create(:user, account: made_before, role: :administrator)

      shown = described_class.new(made_before).facts

      expect(shown).to include(move: nil, move_again_at: nil, site: nil)
      # The help center of such an account is made when its page is opened.
      expect(shown[:help_center]).to include(portal: made_before.portals.sole.slug, open: false)
    end

    it 'waits for an hour, and is late then' do
      expect(facts).to include(move: { state: 'reading' }, move_again_at: start + 1.hour)
      travel(59.minutes)
      expect(facts[:move]).to eq(state: 'reading')
      travel(1.minute)
      expect(facts).to include(move: { state: 'late' }, move_again_at: nil)
    end

    it 'says why the site was not read, and where it leads' do
      answered(unreadable(account, 'forbidden'))
      expect(facts[:move]).to eq(state: 'unreadable', host: 'example.com', leads_to: nil)

      wish_again(account)
      answered(unreadable(account, 'moved', leads_to: 'shop.example.com'))
      expect(facts[:move]).to eq(state: 'moved', host: 'example.com', leads_to: 'shop.example.com')

      wish_again(account)
      answered(unreadable(account, 'no_address', site_url: nil))
      expect(facts[:move]).to eq(state: 'unreadable', host: nil, leads_to: nil)
    end

    it 'counts what became of the pages, and names those that did not fit and those not found this time' do
      move_site(account, %w[/a /b /c /d].map { |ref| page(ref) })
      article_of(account, '/b').update!(content: 'Mine now')
      article_of(account, '/c').destroy!

      left_out = [{ ref: '/terms', title: 'Terms', reason: 'too_long' }, { ref: '/old', reason: 'too_many' }, { ref: '/login', reason: 'forbidden' }]
      move_site(account, [page('/a', 'New title'), page('/b'), page('/c'), page('/e')], left_out: left_out, left_out_count: 3)

      expect(facts[:move]).to eq(state: 'read', host: 'example.com', articles: 2, kept: 2, no_room: ['Terms', '/old'],
                                 not_found: [named('Title of /d')])
    end

    it 'names a page there was no room for this time as that alone, also when it is an article from a time before' do
      move_site(account, %w[/a /terms /old /gone].map { |ref| page(ref) })
      left_out = [{ ref: '/terms', title: 'Terms', reason: 'too_long' }, { ref: '/old', title: 'Old', reason: 'too_many' },
                  { ref: '/gone', title: 'Gone', reason: 'no_answer' }]
      move_site(account, [page('/a')], left_out: left_out, left_out_count: 3)

      expect(facts[:move]).to include(no_room: %w[Terms Old], not_found: [named('Title of /gone')])

      # The same path of another site is another page.
      move_site(account, [page('/a', 'Of the other site')], site_url: 'https://other.example', left_out: left_out, left_out_count: 3)
      expect(facts[:move][:not_found].pluck(:title)).to eq(%w[/a /terms /old /gone].map { |ref| "Title of #{ref}" })
    end

    it 'says when the site can be moved again after the third time in a day' do
      2.times do
        answered(unreadable(account, 'no_answer'))
        travel(1.minute)
        raise 'refused' unless move_of(account).ask(person)
      end
      answered(unreadable(account, 'no_answer'))

      expect(facts[:move_again_at]).to eq(start + 1.day)
    end
  end

  # As the app's answer, without the request.
  def answered(body)
    Inclamo::Provisioning::SitePages.new(account.id, Inclamo::Provisioning::SitePagesPayload.new(JSON.generate(body))).call
  end

  it 'says whether the help center is open, where it is, and how many articles are published there' do
    article('Delivery')
    article('Draft', status: :draft)
    article('Elsewhere', portal: create(:portal, account: account))

    expect(facts[:help_center]).to eq(portal: own.slug, locale: 'en', domain: nil, open: false, published: 1)
    own.update!(archived: false, custom_domain: 'help.example.com')
    expect(facts[:help_center]).to include(open: true, domain: 'help.example.com')
  end
end
