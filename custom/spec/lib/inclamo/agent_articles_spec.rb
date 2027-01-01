# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# Which articles the AI agent of a website's account answers from, in which order,
# and which there is no room for (capability website-account-agent-connection).
RSpec.describe Inclamo::AgentArticles do
  include_context 'with app provisioning'
  include SitePages

  let(:account) { account_with_site }
  let(:own) { move_of(account).portal }

  # Written by a person, `minutes` ago.
  def written(title, content = 'Text', minutes: 0, portal: own, **)
    travel_to(minutes.minutes.ago) { create(:article, portal: portal, title: title, content: content, **) }
  end

  def titles
    described_class.new(account).texts.pluck(:title)
  end

  def left_out
    described_class.new(account).left_out.map(&:title)
  end

  it 'are all published articles of the account, as they are live, with nothing else of them' do
    second = create(:portal, account: account, config: { default_locale: 'uk', allowed_locales: %w[uk] })
    first = written('Delivery', "## When\n\nOn weekdays.", minutes: 1, description: 'For search engines')
    other = written('Оплата', 'Карткою.', minutes: 2, portal: second, locale: 'uk')
    written('Not yet', status: :draft)
    written('No more', status: :archived)
    create(:article, title: 'Of another account')

    expect(described_class.new(account).texts)
      .to eq([{ id: first.id, title: 'Delivery', content: "## When\n\nOn weekdays." }, { id: other.id, title: 'Оплата', content: 'Карткою.' }])
  end

  it 'are none where nothing is published' do
    written('Not yet', status: :draft)

    expect(described_class.new(account)).to have_attributes(texts: [], left_out: [])
  end

  it 'are none of a help center that was deleted, before Chatwoot has removed them' do
    written('Gone', portal: create(:portal, account: account)).portal.destroy!
    kept = written('Kept')

    expect(account.articles.published.count).to eq(2)
    expect(titles).to eq([kept.title])
  end

  describe 'the order' do
    it 'has what a person wrote or changed first, the last changed first, and then the pages of the site as they came' do
      travel_to(1.hour.ago) { move_site(account, [page('/a', 'A'), page('/b', 'B'), page('/c', 'C')]) }
      written('Oldest', minutes: 50)
      written('Older', minutes: 40)
      travel_to(30.minutes.ago) { article_of(account, '/b').update!(content: 'By a person') }

      expect(titles).to eq(%w[B Older Oldest A C])
    end

    it 'has the order of the last answer, and then the pages that one did not have' do
      move_site(account, [page('/a', 'A'), page('/b', 'B'), page('/c', 'C')])
      move_site(account, [page('/c', 'C'), page('/a', 'A')])

      expect(titles).to eq(%w[C A B])
    end

    it 'has the pages of an earlier site last' do
      move_site(account, [page('/a', 'Old A'), page('/b', 'Old B')])
      move_site(account, [page('/a', 'New A')], site_url: 'https://new.example')

      expect(titles).to eq(['New A', 'Old A', 'Old B'])
    end

    it 'is no other for an article of the site that was put in another category, or unpublished and published again' do
      move_site(account, [page('/a', 'A'), page('/b', 'B')])
      article_of(account, '/b').tap { |article| [:draft, :published].each { |status| article.update!(status: status) } }
      article_of(account, '/b').update!(category: create(:category, portal: own, account: account), description: 'For search engines')

      expect(titles).to eq(%w[A B])
    end
  end

  it 'have the live text while a change is not published, in the same place' do
    move_site(account, [page('/a', 'A', 'Live'), page('/b', 'B')])
    before = described_class.new(account).texts
    account.articles.each { |article| article.update!(draft_title: 'Staged', draft_content: 'Staged') }

    expect(described_class.new(account).texts).to eq(before)
  end

  describe 'the room' do
    it 'is for 40,000 characters of titles and texts, in any letters' do
      written('Їжа', 'ї' * 19_997, minutes: 2)
      last = written('Їжак', 'є' * 19_996, minutes: 1)
      expect(described_class.new(account).texts.sum { |text| text[:title].length + text[:content].length }).to eq(40_000)
      expect(left_out).to eq([])

      # One character more.
      travel_to(1.minute.ago) { last.update!(content: 'є' * 19_997) }

      expect(titles).to eq(['Їжак'])
      expect(left_out).to eq(['Їжа'])
    end

    it 'passes over one that does not fit, and has the next' do
      written('Short', minutes: 3)
      written('Long', 'x' * 19_000, minutes: 2)
      written('First', 'x' * 15_000, minutes: 1)
      written('Just written', 'x' * 10_000)

      expect(titles).to eq(['Just written', 'First', 'Short'])
      expect(left_out).to eq(['Long'])
    end

    it 'is for a number of articles too, however short they are' do
      stub_const("#{described_class}::MOST", 2)
      written('Third', minutes: 3)
      written('Second', minutes: 2)
      written('First')

      expect(titles).to eq(%w[First Second])
      expect(left_out).to eq(%w[Third])
    end

    it 'goes to what a person just wrote before the pages of a site' do
      move_site(account, [page('/a', 'A', 'a' * 19_990), page('/b', 'B', 'b' * 19_990)])
      written('Just written', 'x' * 5_000)

      expect(titles).to eq(['Just written', 'A'])
      expect(left_out).to eq(['B'])
    end
  end

  # What a page was written as is compared in the database, and told apart there as
  # it is here.
  it 'know a page by the same digest in the database as in the code' do
    article = written("A\nb", "c \\ \"d\" <é> 🚲\r\n")

    expect(Article.where(id: article.id).pick(Arel.sql(Inclamo::SiteArticle::LIVE_DIGEST)))
      .to eq(Inclamo::SiteArticle.digest_of(article.title, article.content))
    expect(Inclamo::SiteArticle.digest_of('ab', 'c')).not_to eq(Inclamo::SiteArticle.digest_of('a', 'bc'))
  end
end
