# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# The pages of a site become articles, and nothing a person did is taken back
# (capability website-account-agent-connection).
RSpec.describe Inclamo::SiteArticles do
  include_context 'with app provisioning'
  include SitePages

  let(:account) { account_with_site(email: 'sam@example.test') }
  let(:person) { User.from_email('sam@example.test') }
  let(:own) { move_of(account).portal }
  let(:first_pages) { [page('/a'), page('/b')] }
  # What the site says the next time.
  let(:newer) { [page('/a', 'Newer a', 'Newer text of a'), page('/b', 'Newer b', 'Newer text of b')] }

  def row_of(ref, host: 'example.com')
    Inclamo::SiteArticle.find_by!(account_id: account.id, host: host, ref: ref)
  end

  # Every article of the account as a reader has it.
  def texts
    account.articles.order(:id).pluck(:title, :content)
  end

  # Names of the articles whose page the last answer did not have.
  def not_sent
    Inclamo::SiteArticle.not_sent.where(account_id: account.id).map { |row| row.article.title }
  end

  # The person does something to the article of /a between two moves. It stays as
  # they left it, and the other article is replaced.
  def expect_left_alone
    move_site(account, first_pages)
    article = article_of(account, '/a')
    yield article

    expect { expect(move_site(account, newer)).to eq('kept' => 1, 'replaced' => 1) }.not_to(change { article.reload.attributes })
    expect(article_of(account, '/b')).to have_attributes(title: 'Newer b', content: 'Newer text of b')
  end

  describe 'new pages' do
    it 'become published articles of the account\'s person in its own closed help center, in the order they came' do
      by_hand = create(:portal, account: account)
      pages = Array.new(9) { |number| page("/page-#{number}") }

      expect(move_site(account, pages)).to eq('made' => 9)

      expect(own.articles.order(:position).map { |article| [article.title, article.content] })
        .to eq(pages.map { |page| page.values_at(:title, :content) })
      expect(own.articles).to all(have_attributes(status: 'published', author: person, account_id: account.id, locale: 'en'))
      expect(own.reload).to be_archived
      expect(by_hand.articles).to be_empty
      expect(Inclamo::SiteArticle.where(account_id: account.id).order(:position).pluck(:ref, :position))
        .to eq(pages.each.with_index(1).map { |page, place| [page[:ref], place] })
    end

    it 'are the oldest administrator\'s when the person is gone' do
      oldest = create(:user, account: account, role: :administrator)
      create(:user, account: account, role: :administrator)
      person.destroy!

      move_site(account, [page('/a')])

      expect(article_of(account, '/a').author).to eq(oldest)
    end

    it 'are the oldest administrator\'s when the person left the account' do
      oldest = create(:user, account: account, role: :administrator)
      account.account_users.find_by!(user: person).destroy!

      move_site(account, [page('/a')])

      expect(article_of(account, '/a').author).to eq(oldest)
    end

    it 'take the longest title, text and address there can be' do
      longest = page("/#{'я' * 999}", 'ж' * 255, 'ї' * 20_000)

      expect(move_site(account, [longest])).to eq('made' => 1)

      expect(article_of(account, longest[:ref])).to have_attributes(title: longest[:title], content: longest[:content])
    end
  end

  describe 'an article nobody touched' do
    it 'gets the newer text of its page, and its author stays' do
      move_site(account, first_pages)
      before = article_of(account, '/a')

      expect(move_site(account, [newer.first, first_pages.last])).to eq('replaced' => 1, 'same' => 1)

      expect(article_of(account, '/a'))
        .to have_attributes(id: before.id, title: 'Newer a', content: 'Newer text of a', author: person, slug: before.slug)
      # It is still untouched: the next newer text is taken too.
      expect(move_site(account, first_pages)).to eq('replaced' => 1, 'same' => 1)
      expect(article_of(account, '/a').title).to eq('Title of /a')
    end

    it 'gets it also when its author was deleted' do
      create(:user, account: account, role: :administrator)
      move_site(account, first_pages)
      Article.where(portal: own).update_all(author_id: nil) # rubocop:disable Rails/SkipsModelValidations

      expect(move_site(account, newer)).to eq('replaced' => 2)
      expect(article_of(account, '/a').author).to eq(person)
    end

    it 'keeps its place and its category, and is replaced all the same' do
      move_site(account, first_pages)
      category = create(:category, portal: own, account: account, locale: 'en')
      # Chatwoot puts an article that gets a category last in it.
      article_of(account, '/a').update!(category: category)
      article_of(account, '/a').update!(position: 70)

      expect(move_site(account, newer)).to eq('replaced' => 2)
      expect(article_of(account, '/a')).to have_attributes(position: 70, category: category, title: 'Newer a')
    end
  end

  describe 'an article a person worked on' do
    it 'stays when they changed its text' do
      expect_left_alone { |article| article.update!(content: 'By hand') }
    end

    it 'stays when they changed its title' do
      expect_left_alone { |article| article.update!(title: 'By hand') }
    end

    it 'stays when a change of theirs is not published yet, and so does the change' do
      expect_left_alone { |article| article.update!(draft_content: 'Being written') }
      expect(article_of(account, '/a').draft_content).to eq('Being written')
    end

    it 'stays when a new title of theirs is not published yet' do
      expect_left_alone { |article| article.update!(draft_title: 'Being written') }
    end

    it 'stays when they took it from the published ones' do
      expect_left_alone { |article| article.update!(status: :draft) }
    end

    it 'stays when they archived it' do
      expect_left_alone { |article| article.update!(status: :archived) }
    end

    it 'is not made again when they deleted it, and the others go on' do
      move_site(account, first_pages)
      article_of(account, '/a').destroy!

      2.times { expect(move_site(account, newer)).to include('deleted' => 1) }

      expect(texts).to eq([['Newer b', 'Newer text of b']])
    end

    it 'is replaced again once it reads as we wrote it' do
      move_site(account, first_pages)
      article_of(account, '/a').update!(content: 'By hand')
      article_of(account, '/a').update!(content: 'Text of /a')

      expect(move_site(account, newer)).to eq('replaced' => 2)
    end
  end

  describe 'a page that was not handed over' do
    it 'leaves its article as it is, which is named until the page comes again' do
      move_site(account, first_pages)
      expect(not_sent).to eq([])

      expect(move_site(account, newer.first(1))).to eq('replaced' => 1)
      expect(not_sent).to eq(['Title of /b'])
      expect(article_of(account, '/b')).to be_published

      expect(move_site(account, newer)).to eq('same' => 1, 'replaced' => 1)
      expect(not_sent).to eq([])
    end

    it 'is not named when its article was deleted' do
      move_site(account, first_pages)
      article_of(account, '/b').destroy!

      move_site(account, first_pages.first(1))

      expect(not_sent).to eq([])
    end
  end

  describe 'a help center a person took apart' do
    it 'is filled again when every article of the site was deleted' do
      move_site(account, first_pages)
      own.articles.destroy_all

      expect(move_site(account, newer)).to eq('made' => 2)
      expect(texts).to eq([['Newer a', 'Newer text of a'], ['Newer b', 'Newer text of b']])
      expect(Inclamo::SiteArticle.where(account_id: account.id).count).to eq(2)
    end

    # Chatwoot removes the articles of a deleted help center a little later.
    it 'is made anew, closed, when it was deleted, and its articles too' do
      move_site(account, first_pages)
      old = own
      old.destroy!

      expect(move_site(account, newer)).to eq('made' => 2)

      expect(move_of(account).portal).to be_archived.and have_attributes(id: a_value > old.id)
      expect(move_of(account).portal.articles.pluck(:title)).to contain_exactly('Newer a', 'Newer b')
      expect(article_of(account, '/a').portal_id).to eq(move_of(account).portal_id)
    end

    it 'is not the one a person made, whose articles are never written to' do
      by_hand = create(:portal, account: account)
      written = create(:article, account: account, portal: by_hand, author: person, title: 'Title of /a', content: 'Text of /a')
      before = written.reload.attributes

      2.times { move_site(account, newer) }

      expect(written.reload.attributes).to eq(before)
      expect(by_hand.articles.count).to eq(1)
    end
  end

  describe 'another site with the same paths' do
    it 'has all its pages made, and the articles of the old one stay and are named' do
      move_site(account, first_pages + [page('/c')])
      article_of(account, '/a').update!(content: 'By hand')
      article_of(account, '/b').destroy!

      expect(move_site(account, newer, site_url: 'https://other.example')).to eq('made' => 2)

      expect(article_of(account, '/a').content).to eq('By hand')
      expect(article_of(account, '/b')).to be_nil
      expect(article_of(account, '/a', host: 'other.example').content).to eq('Newer text of a')
      expect(not_sent).to contain_exactly('Title of /a', 'Title of /c')
    end

    it 'is not the same site under www. or another letter case' do
      move_site(account, first_pages)

      expect(move_site(account, first_pages, site_url: 'https://WWW.Example.com')).to eq('same' => 2)
    end
  end
end
