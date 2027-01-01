# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')
require Rails.root.join('custom/spec/support/website_accounts_not_migrated')

# Who is let into a help center from outside (Inclamo::HelpCenterDoor): every
# public address of it, here and on a domain of its own.
RSpec.describe 'The door of a help center', type: :request do
  include_context 'with app provisioning'
  include SitePages

  words = 'We deliver on weekdays'
  domain = 'help.example.test'
  pages = {
    'its home' => '/hc/%<slug>s',
    'its home in a language' => '/hc/%<slug>s/en',
    'its list of addresses' => '/hc/%<slug>s/sitemap.xml',
    'its search' => '/hc/%<slug>s/en/search?query=deliver',
    'its articles' => '/hc/%<slug>s/en/articles',
    'its articles as data' => '/hc/%<slug>s/en/articles.json',
    'its categories' => '/hc/%<slug>s/en/categories',
    'its categories as data' => '/hc/%<slug>s/en/categories.json',
    'a category' => '/hc/%<slug>s/en/categories/delivery',
    'the articles of a category' => '/hc/%<slug>s/en/categories/delivery/articles',
    'an article' => '/hc/%<slug>s/articles/%<article>s',
    'an article in Markdown' => '/hc/%<slug>s/articles/%<article>s.md',
    'the picture that counts readers' => '/hc/%<slug>s/articles/%<article>s.png'
  }

  let(:account) { account_with_site }
  let(:own) { account.portals.sole }
  let(:article) { add_article(own) }

  before do
    # The pages are drawn from built assets, which a test environment does not have.
    allow(ViteRuby.instance.manifest).to receive(:path_for) { |name, **| "/vite-test/#{name}" }
    # What is not found is answered as in production, not with a developer's page.
    allow(Rails.application).to receive(:env_config)
      .and_return(Rails.application.env_config.merge('action_dispatch.show_detailed_exceptions' => false))
    host! URI.parse(ProvisioningRequests::HELPDESK_URL).host
  end

  def add_article(portal, **)
    category = create(:category, portal: portal, account: portal.account, locale: 'en', name: 'Delivery', slug: 'delivery')
    create(:article, portal: portal, account: portal.account, category: category, author: portal.account.administrators.first || create(:user),
                     title: 'Delivery', content: 'We deliver on weekdays', **)
  end

  def open_up(portal = own)
    portal.update!(archived: false)
  end

  def visit(page, portal: own, of: article)
    get format(page, slug: portal.slug, article: of.slug)
    response
  end

  define_method(:expect_shut) do
    expect(response).to have_http_status(:not_found)
    [words, account.name, own.slug].each { |word| expect(response.body).not_to include(word) }
  end

  # An address Chatwoot adds one day is found here before a stranger finds it.
  it 'is asked at every public address of Chatwoot\'s' do
    actions = ->(addresses) { addresses.map { |to| to.values_at(:controller, :action) }.uniq }
    of_chatwoot = Rails.application.routes.routes.map(&:defaults).select { |to| to[:controller].to_s.start_with?('public/api/v1/portals') }
    here = pages.values.map do |page|
      Rails.application.routes.recognize_path(format(page, slug: 'a-slug', article: 'an-article').split('?').first)
    end

    expect(actions.call(here)).to match_array(actions.call(of_chatwoot))
  end

  pages.each do |what, page|
    describe what do
      it 'is not there while the help center is closed, by its address or on its domain' do
        visit(page)
        expect_shut

        own.update!(custom_domain: domain)
        host! domain
        visit(page)
        expect_shut
      end

      it 'is there once it is open, and not when the account is suspended' do
        open_up
        own.update!(custom_domain: domain)
        [URI.parse(ProvisioningRequests::HELPDESK_URL).host, domain].each do |host|
          account.active!
          host! host
          expect(visit(page).status).to be_between(200, 399)

          account.suspended!
          visit(page)
          expect_shut
        end
      end
    end
  end

  it 'shows the same 404 for a closed one and for one that does not exist' do
    visit(pages['its home in a language'])
    closed = [response.status, response.media_type, response.body]
    get '/hc/no-such-help-center/en'

    expect([response.status, response.media_type, response.body]).to eq(closed)

    # A word that is no text at all is no token either.
    [own.slug, 'no-such-help-center'].product(['', '/en', "/articles/#{article.slug}"], ['[]', '[a]']).each do |slug, page, form|
      get "/hc/#{slug}#{page}?preview_token#{form}=x"
      expect([response.status, response.media_type, response.body]).to eq(closed)
    end
  end

  it 'counts no reader of a closed one' do
    expect { visit(pages['the picture that counts readers']) }.not_to(change { article.reload.views })

    open_up
    expect { visit(pages['the picture that counts readers']) }.to change { article.reload.views.to_i }.by(1)
  end

  # There Chatwoot serves the help center of the domain, whichever one the
  # address names.
  it 'is asked on the domain of a closed one under any other name too' do
    article
    own.update!(custom_domain: domain)
    host! domain
    ['no-such-help-center', create(:portal).slug].each do |slug|
      %W[/hc/#{slug}/en /hc/#{slug}/en/articles.json /hc/#{slug}/articles/#{article.slug}].each do |path|
        own.update!(archived: true)
        get path
        expect_shut

        open_up
        get path
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'the first page of a domain' do
    before do
      article
      own.update!(custom_domain: domain)
      host! domain
    end

    it 'is not there while the help center is closed or its account suspended' do
      get '/'
      expect_shut

      open_up
      get '/'
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(own.name)

      account.suspended!
      get '/'
      expect_shut
    end

    it 'is the dashboard at the helpdesk\'s own address' do
      host! URI.parse(ProvisioningRequests::HELPDESK_URL).host
      get '/app/login'

      expect(response).to have_http_status(:ok)
    end
  end

  it 'has the analytics an administrator added on its own domain alone' do
    analytics = { 'analytics' => { 'gtm_container_id' => 'GTM-OWN1' } }
    own.update!(custom_domain: domain, config: analytics)
    drawn = pages.values_at('its home in a language', 'its search', 'a category', 'an article')
    seen = -> { [response.status, response.body.include?('GTM-OWN1')] }
    opened = ->(portal, of) { drawn.map { |page| visit(page, portal: portal, of: of) && seen.call }.uniq }
    get "/hc/#{own.slug}/articles/#{article.slug}", params: { preview_token: Inclamo::ArticlePreview.token(article) }
    expect(seen.call).to eq([200, false])

    open_up
    expect(opened.call(own, article)).to eq([[200, false]])
    expect(own.reload.analytics).to eq(analytics['analytics'])

    others = create(:portal, config: analytics)
    of_others = add_article(others)
    expect(opened.call(others, of_others)).to eq([[200, false]])
    # An installation of one company, without the store app.
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: nil) { expect(opened.call(others, of_others)).to eq([[200, true]]) }
    host! domain
    expect(opened.call(own, article)).to eq([[200, true]])
  end

  it 'links to the site by an address alone' do
    saved = ->(link) { create(:portal).tap { |portal| portal.update(homepage_link: link) }.errors[:homepage_link] }

    expect(['https://own.example', 'own.example:8080', 'www.own.example/data:1', '/shop', '', nil].map(&saved)).to all(be_empty)
    scripts = ['javascript:x()', ' JavaScript:x()', "java\nscript:x()", "\u0001javascript\t:x()", 'data:text/html,x', 'vbscript:x']
    expect(scripts.map(&saved)).to all(eq(['is invalid']))
  end

  describe 'a link to look at one article' do
    def preview(token, of: article)
      get "/hc/#{own.slug}/articles/#{of.slug}", params: { preview_token: token }
      response
    end

    it 'opens that article of a closed one for its time, and nothing else' do
      token = Inclamo::ArticlePreview.token(article)
      other = create(:article, portal: own, account: account, author: account.administrators.first, content: words)

      expect(preview(token)).to have_http_status(:ok)
      expect(response.body).to include(words)
      expect(response.headers['Cache-Control']).to include('no-store')

      preview(token, of: other)
      expect_shut
      # Every other address, also when the article is named beside the token.
      (pages.values - [pages['an article']]).each do |page|
        address = format(page, slug: own.slug, article: article.slug)
        expect { get address, params: { preview_token: token, article_slug: article.slug } }.not_to(change { article.reload.views })
        expect_shut
      end
      preview('made-up')
      expect_shut
      travel(6.minutes) { preview(token) }
      expect_shut
    end

    it 'opens it on its domain too' do
      own.update!(custom_domain: domain)
      host! domain

      expect(preview(Inclamo::ArticlePreview.token(article))).to have_http_status(:ok)
    end

    it 'opens nothing of a suspended account' do
      token = Inclamo::ArticlePreview.token(article)
      account.suspended!

      preview(token)
      expect_shut
    end
  end

  # How it was made is what counts, not what is connected to it later.
  it 'stands where it stood after the account connected a store by hand' do
    create(:inclamo_shopify_connection, account: account)
    visit(pages['an article'])
    expect_shut

    open_up
    expect(visit(pages['an article'])).to have_http_status(:ok)
    account.suspended!
    visit(pages['an article'])
    expect_shut
  end

  # Chatwoot deletes an account first and its help centers a little later, and by
  # then nothing says that it was a website's.
  it 'is shut for a help center whose account is gone already' do
    open_up
    article
    own.update!(custom_domain: domain)
    Account.where(id: account.id).delete_all
    expect(Portal.exists?(own.id)).to be(true)

    visit(pages['an article'])
    expect_shut
    host! domain
    visit(pages['an article'])
    expect_shut
    get '/'
    expect_shut
  end

  describe 'any other account' do
    # A store's account as the store app makes it, and one made by hand.
    {
      'of a store' => -> { provision && provisioned.account },
      'made by hand' => -> { create(:account) }
    }.each do |which, make|
      it "#{which} has its help center as Chatwoot serves it" do
        other = instance_exec(&make)
        portal = create(:portal, account: other, custom_domain: domain)
        written = add_article(portal)

        pages.each_value { |page| expect(visit(page, portal: portal, of: written).status).to be_between(200, 399) }
        other.suspended!
        expect(visit(pages['an article'], portal: portal, of: written)).to have_http_status(:ok)

        host! domain
        expect(visit(pages['an article'], portal: portal, of: written)).to have_http_status(:ok)
        get '/'
        expect(response).to have_http_status(:ok)
      end
    end
  end

  describe 'before the migrations have run' do
    include_context 'without the table of website accounts'

    it 'leaves every help center as it was' do
      portal = create(:portal)

      expect(visit(pages['an article'], portal: portal, of: add_article(portal))).to have_http_status(:ok)
    end
  end
end
