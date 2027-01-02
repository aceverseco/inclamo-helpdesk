# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')
require Rails.root.join('custom/spec/support/at_once')

# The same answer of the store app at the same moment in two workers, and a
# person at work meanwhile. Each has a database connection of its own and has to
# see the other's commit, so these examples run outside a transaction and remove
# what they made.
RSpec.describe Inclamo::Provisioning::SitePages do
  include SitePages
  include ActiveJob::TestHelper

  self.use_transactional_tests = false

  let(:account) { @account } # rubocop:disable RSpec/InstanceVariable
  let(:pages) { Array.new(3) { |number| page("/page-#{number}") } }

  before { @account = account_with_site }

  after do
    user = account.users.sole
    Article.where(account_id: account.id).delete_all
    Portal.where(account_id: account.id).delete_all
    Channel::WebWidget.where(account_id: account.id).delete_all
    remove_account(account, user)
  end

  def attempt(body)
    -> { described_class.new(account.id, Inclamo::Provisioning::SitePagesPayload.new(body)).call }
  end

  # The first is held while it writes its first article, so the second certainly
  # arrives while nothing of the first is committed.
  it 'makes each article once' do
    body = JSON.generate(answer(account, pages))

    waited, first, second = one_held(Inclamo::SiteArticle, :create!, attempt(body), attempt(body))

    expect(waited).to be(true)
    expect([first, second]).to eq(%w[taken existed])
    expect(account.articles.pluck(:title)).to match_array(pages.pluck(:title))
  end

  it 'makes one help center for an account without one' do
    move_of(account).update!(portal: nil)
    Portal.where(account_id: account.id).delete_all
    make = -> { Inclamo::SiteMove.of(Account.find(account.id)).help_center.id }

    waited, first, second = one_held(Portal, :create!, make, make)

    expect(waited).to be(true)
    expect(first).to eq(second)
    expect(Portal.where(account_id: account.id).count).to eq(1)
  end

  it 'finds what a person changed at that moment' do
    described_class.new(account.id, Inclamo::Provisioning::SitePagesPayload.new(JSON.generate(answer(account, pages)))).call
    wish_again(account)
    article = article_of(account, '/page-0')
    newer = JSON.generate(answer(account, pages.map { |page| page.merge(content: 'Newer') }))
    # The person's change is written and not committed yet when the move comes.
    by_hand = lambda do
      Article.transaction do
        Article.lock.find(article.id).update!(content: 'By hand')
        Inclamo::SiteArticle.digest_of('held', 'here')
      end
    end

    waited, = one_held(Inclamo::SiteArticle, :digest_of, by_hand, attempt(newer))

    expect(waited).to be(true)
    expect(article.reload.content).to eq('By hand')
    expect(move_of(account).counts).to eq('kept' => 1, 'replaced' => 2)
  end

  # The site is moved again and held before it writes to the first article it
  # knows, and the person is at work meanwhile. What came to both of them.
  def moved_again_while(pages, &person)
    wish_again(account)
    one_held(Inclamo::SiteArticle, :digest_of, attempt(JSON.generate(answer(account, pages))), person)
  end

  describe 'with articles from a move before' do
    let(:newer) { pages.reverse.map { |page| page.merge(content: 'Newer') } }
    let(:articles) { pages.map { |page| article_of(account, page[:ref]) } }

    before { described_class.new(account.id, Inclamo::Provisioning::SitePagesPayload.new(JSON.generate(answer(account, pages)))).call }

    it 'lets a person delete one of them, and that one stays deleted' do
      expect(moved_again_while(newer) { Article.find(articles.first.id).destroy! && 'deleted' }).to eq([true, 'taken', 'deleted'])

      expect(account.articles.order(:id).pluck(:id, :content)).to eq(articles.last(2).map { |article| [article.id, 'Newer'] })
      move_site(account, newer)
      expect(move_of(account).counts).to eq('deleted' => 1, 'same' => 2)
    end

    it 'lets a person unpublish several at once' do
      unpublish = -> { Article.transaction { Article.where(id: articles).find_each(&:draft!) } && 'unpublished' }

      expect(moved_again_while(newer, &unpublish)).to match([true, 'taken', anything])
      expect(account.articles.map(&:status)).to all(eq('draft'))
    end
  end

  # Chatwoot removes the articles of a help center in a job after it.
  it 'leaves no article behind when a person deletes the help center meanwhile' do
    own = move_of(account).portal
    first, second = perform_enqueued_jobs(only: ActiveRecord::DestroyAssociationAsyncJob) do
      one_held(Inclamo::SiteArticle, :digest_of, attempt(JSON.generate(answer(account, pages))), -> { Portal.find(own.id).destroy! && 'deleted' })
    end.last(2)

    expect([first, second]).to eq(%w[taken deleted])
    expect(Article.where(account_id: account.id)).to be_empty
    expect(move_of(account).portal).to be_nil
  end
end
