# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')
require Rails.root.join('custom/spec/support/site_pages')

# What the store app is told of an active website account beside its state and its
# address: the articles its AI agent answers from, the wish to have its site moved
# into them, and its language (docs/app-website-account.md, part 1). A person's
# work on an article is done by Chatwoot's own addresses here: the job sees a
# change by what Chatwoot leaves of it in the database.
RSpec.describe 'The store app is told of the articles', type: :request do
  include_context 'with the app told of website accounts'
  include SitePages

  let(:start) { Time.utc(2027, 1, 1, 10) }
  let(:account) { account_with_site(email: 'sam@example.test') }
  let(:person) { account.administrators.first }
  let(:own) { move_of(account).portal }
  let(:first) { article('First') }

  before { travel_to(start) }
  after { travel_back }

  def run_later(length = 1.minute)
    travel(length)
    run
  end

  def article(title, content = "Text of #{title}", portal: own, **)
    create(:article, portal: portal, author: person, title: title, content: content, **)
  end

  # One written after those that are there.
  def another(title)
    travel(1.second)
    article(title)
  end

  # As the dashboard asks Chatwoot for it.
  def by_the_person(method, path, body = nil)
    public_send(method, "/api/v1/accounts/#{account.id}/portals/#{own.slug}/articles#{path}", params: body, as: :json,
                                                                                              headers: person.create_new_auth_token)
    expect(response).to have_http_status(:success)
  end

  # The titles of each set the app was sent, nil where there was none.
  def sets
    said.map { |_, body| body['articles']&.pluck('title') }
  end

  it 'as they are live, with the language and the open wish, and with nothing about a person' do
    stub_app { |id, body| confirmation(id, body['state'], move_site: 'taken') }
    account.update!(locale: 'uk')
    text = article('Доставка', "## Коли\n\nУ будні, <b>9–18</b>.")
    create(:article, title: 'Of another account')

    run

    expect(said.sole.second).to eq(
      'contract' => 2, 'helpdesk_url' => ProvisioningRequests::HELPDESK_URL, 'state' => 'active', 'created_at' => '2027-01-01T10:00:00Z',
      'site_url' => 'https://example.com', 'language' => 'uk', 'move_site' => '2027-01-01T10:00:00Z',
      'articles' => [{ 'id' => text.id, 'title' => 'Доставка', 'content' => "## Коли\n\nУ будні, <b>9–18</b>." }]
    )
  end

  it 'in English words for every language but Ukrainian' do
    stub_app
    account.update!(locale: 'pl')

    run

    expect(said.sole.second['language']).to eq('en')
  end

  it 'with the wish until it is answered, and then with none and the new articles' do
    stub_app
    account
    run
    run_later
    move_site(account, [page('/a', 'A'), page('/b', 'B')])
    run_later
    run_later

    expect(said.map { |_, body| [body['move_site'], body['articles'].pluck('title')] }).to eq([['2027-01-01T10:00:00Z', []], [nil, %w[A B]]])

    wish_again(account)
    run_later
    expect(said.last.second['move_site']).to eq(move_of(account).asked_at.utc.iso8601)
  end

  it 'in the order of the last answer, also when no text of it is another one' do
    stub_app
    move_site(account, [page('/a', 'A'), page('/b', 'B')])
    run
    wish_again(account)
    run_later
    move_site(account, [page('/b', 'B'), page('/a', 'A')])
    run_later

    expect(sets).to eq([%w[A B], %w[A B], %w[B A]])
  end

  describe 'after a change' do
    before do
      stub_app
      first
      run
      said.clear
    end

    it 'of an article that is published, by the next run and once, with this one first' do
      by_the_person(:post, '', { article: { title: 'Draft', content: 'Text', author_id: person.id, status: 'draft' } })
      run_later
      expect(said).to be_empty

      by_the_person(:patch, "/#{account.articles.draft.sole.id}", { article: { status: 'published' } })
      run_later
      run_later

      expect(sets).to eq([%w[Draft First]])
    end

    it 'of the live text, and not of one that is not published yet, and not when it is read' do
      by_the_person(:patch, "/#{first.id}", { article: { draft_title: 'Changed', draft_content: 'Changed text' } })
      own.update!(archived: false)
      host! URI.parse(ProvisioningRequests::HELPDESK_URL).host
      get "/hc/#{own.slug}/articles/#{first.slug}.png"
      run_later
      expect(first.reload).to have_attributes(draft_title: 'Changed', views: 1)
      expect(said).to be_empty

      # "Publish changes" of the editor.
      by_the_person(:patch, "/#{first.id}", { article: { title: 'Changed', content: 'Changed text', draft_title: nil, draft_content: nil } })
      run_later
      expect(said.sole.second['articles']).to eq([{ 'id' => first.id, 'title' => 'Changed', 'content' => 'Changed text' }])
    end

    it 'of one that is unpublished or deleted, down to none' do
      second = another('Second')
      run_later
      by_the_person(:patch, "/#{second.id}", { article: { status: 'draft' } })
      run_later
      by_the_person(:delete, "/#{first.id}")
      run_later
      run_later

      expect(sets).to eq([%w[Second First], %w[First], []])
    end

    it 'of many at once' do
      more = [article('Second', status: :draft), article('Third', status: :draft)]
      by_the_person(:patch, '/bulk_actions/update_status', { ids: more.map(&:id), status: 'published' })
      run_later
      by_the_person(:patch, '/bulk_actions/update_status', { ids: [first.id, *more.map(&:id)], status: 'archived' })
      run_later

      expect(sets).to match([a_collection_containing_exactly('First', 'Second', 'Third'), []])
    end

    it 'of the help center, when it is deleted' do
      own.destroy!
      run_later

      expect(account.articles.published.count).to eq(1)
      expect(sets).to eq([[]])
    end

    # Two people at work: what was changed first may be committed last.
    it 'that is seen after a later one' do
      article('Second')
      run_later
      first.update_columns(content: 'Changed', updated_at: Article.maximum(:updated_at) - 1.second) # rubocop:disable Rails/SkipsModelValidations
      run_later

      expect(said.last.second['articles'].pluck('content')).to eq(['Text of Second', 'Changed'])
    end

    it 'that is made while the app is asked, with the run after it' do
      stub_app do |id, body|
        first.update!(title: 'Changed since') if said.size == 1
        confirmation(id, body['state'])
      end
      another('Second')
      3.times { run_later }

      expect(sets).to eq([%w[Second First], ['Changed since', 'Second']])
    end
  end

  describe 'by what the app answers' do
    def status
      Inclamo::WebsiteAccountNotices::Status.new.lines
    end

    it 'refuses them: one line to the operator, and no repeat before they change' do
      stub_app { |id, body| confirmation(id, body['state'], articles: body['articles'].empty? ? 'taken' : 'refused') }
      first
      run
      3.times { run_later(1.day) }

      expect(sets).to eq([%w[First]])
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', last_code: 'articles_refused')
      expect(lines).to eq(["The store app was told of 1 website account (#{account.id}), and refused its articles. It keeps those it has, and is " \
                           "not sent these again before one changes. Installation: #{ProvisioningRequests::HELPDESK_URL}."])
      expect(status).to include('Without the articles: 1', "  account #{account.id}: articles_refused, since 2027-01-01T10:00:00Z")

      first.destroy!
      run_later
      expect(sets).to eq([%w[First], []])
      expect(status.join).not_to include('Without the articles')
    end

    it 'has no word for them: the state counts as told, and they are sent again the next day, or when they change' do
      words = {}
      stub_app { |id, body| confirmation(id, body['state']).except(:articles, :move_site).merge(words) }
      first
      run
      expect(notice_of(account)).to have_attributes(confirmed_state: 'active', confirmed_address: nil, last_code: nil, waiting_since: nil)
      run_later(23.hours)
      expect(said.size).to eq(1)
      run_later(1.hour)
      expect(said.size).to eq(2)
      article('Second')
      run_later
      expect(sets.last).to eq(%w[Second First])

      words.update(articles: 'taken', move_site: 'taken')
      3.times { run_later(1.day) }
      expect(said.size).to eq(4)
      expect(lines).to be_empty
    end

    it 'has a word for some of it only: all of it is sent again the next day' do
      stub_app { |id, body| confirmation(id, body['state']).except(:move_site) }
      account

      run
      run_later(1.day)

      expect(said.size).to eq(2)
    end

    it 'names a later time after a hundred sets of a day: not before it, and then what there is by then' do
      stub_app
      first
      run
      said.clear
      stub_app { refusal(429, 'rate_limited', retry_after: '10800') }
      another('Second')
      run_later
      stub_app
      first.update!(title: 'Changed')
      run_later(179.minutes)
      expect(sets).to eq([%w[Second First]])
      run_later

      expect(sets).to eq([%w[Second First], %w[Changed Second]])
      expect(request_ids.uniq.size).to eq(1)
      expect(lines).to be_empty
    end
  end

  it 'never while the account is suspended, and all of it when it is restored' do
    stub_app
    first
    run
    account.update!(status: :suspended)
    run_later
    article('Second')
    account.update!(status: :active)
    run_later

    expect(states_said).to eq(%w[active suspended active])
    expect(said.second.second.keys).to contain_exactly('contract', 'helpdesk_url', 'state', 'created_at', 'site_url')
    expect(sets).to eq([%w[First], nil, %w[Second First]])
  end

  it 'and no word of one is in the log or in what is kept of a request' do
    stub_app
    article('Private title', 'Private text')

    log = logged { run }

    [log, notice_of(account).attributes.to_json, Inclamo::ProvisioningEvent.all.map(&:attributes).to_json].each do |text|
      expect(text).not_to match(/Private|example\.com/)
    end
  end
end
