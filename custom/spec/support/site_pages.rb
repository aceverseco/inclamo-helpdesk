# frozen_string_literal: true

require Rails.root.join('custom/spec/support/provisioning_requests')

# The store app's answers to a wish to move a site into articles
# (docs/app-website-account.md, section 10), on top of ProvisioningRequests,
# which signs them, and the website accounts that wish it.
module SitePages
  SITE = 'https://example.com'
  # The contract's signed examples, letter for letter as in the app's own test: a
  # change of the signed text on one side fails on it.
  EXAMPLES = {
    account: {
      timestamp: 1_800_007_320, request_id: '5b0e7c1a-94d2-4f3b-8e67-1c2d3a4b5f60', path: '/helpdesk/accounts/42',
      body: '{"contract":2,"helpdesk_url":"https://helpdesk.example.com","state":"active","created_at":"2027-01-15T10:00:00Z",' \
            '"site_url":"https://example.com","language":"en","move_site":null,' \
            '"articles":[{"id":7,"title":"Delivery","content":"We deliver on weekdays."}]}',
      signature: 'sha256=49a1dc6d42329057b0ac31c154e6b5e07fcb4cf33e18988852e2521702095daa'
    },
    site_pages: {
      timestamp: 1_800_007_380, request_id: '0d9f2b6e-7a14-4c85-9b3f-6e5d4c3b2a10', path: '/inclamo/provisioning/accounts/42/site-pages',
      body: '{"contract":2,"move_site":"2027-01-15T10:00:00Z","site_url":"https://example.com","outcome":"read",' \
            '"pages":[{"ref":"/delivery","title":"Delivery","content":"## When\n\nWe deliver on weekdays."}],' \
            '"left_out":[{"ref":"/terms","title":"Terms","reason":"too_long"}],"left_out_count":1}',
      signature: 'sha256=a59a25591618dcc9110337f5cbd649f624b5c5f6e4edda48a3c8035ba02e8190'
    },
    agent: {
      timestamp: 1_800_007_440, request_id: 'e41c8a3d-2f70-4b96-a5d8-90b7c6d5e4f3', path: '/inclamo/provisioning/accounts/42/agent',
      body: '{"contract":2,"service_url":"https://agent.example.com/helpdesk","token":"one-time-pairing-token"}',
      signature: 'sha256=4d59bc6c917ef9dcb2c61cd03f0f92c86045142e18c38eaec87133a161bcd42f'
    }
  }.freeze
  EXAMPLES_SECRET = 'test-secret-not-for-production-0123456789abcdef'

  # An account of a website as the sign-up makes it, for a new person.
  def account_with_site(email: "person-#{SecureRandom.hex(4)}@example.test", website_url: SITE, **)
    Inclamo::Provisioning::WebsiteAccountForProvedEmail.new(email: email, website_url: website_url, language: 'en', made_via: 'operator', **)
                                                       .call.account.reload
  end

  def move_of(account)
    Inclamo::SiteMove.find_by!(account_id: account.id)
  end

  # Another wish, when one can be made at the earliest.
  def wish_again(account)
    move = move_of(account)
    move.update!(last_asked: [])
    later = [Time.current, move.asked_at + (move.waiting? ? Inclamo::SiteMove::ANSWER_WITHIN : 1.second)].max
    raise 'the wish was refused' unless move.ask(account.administrators.first, later)

    move
  end

  def page(ref, title = "Title of #{ref}", content = "Text of #{ref}")
    { ref: ref, title: title, content: content }
  end

  def answer(account, pages, site_url: SITE, **with)
    { contract: 2, move_site: move_of(account).asked_at.utc.iso8601, site_url: site_url, outcome: 'read', pages: pages,
      left_out: [], left_out_count: 0 }.merge(with)
  end

  def unreadable(account, reason, **with)
    { contract: 2, move_site: move_of(account).asked_at.utc.iso8601, site_url: SITE, outcome: 'unreadable', reason: reason }.merge(with)
  end

  # Moves the site as the app's answer does, without the request: another wish,
  # unless one waits, and its answer. What became of how many pages.
  def move_site(account, pages, **)
    wish_again(account) unless move_of(account).waiting?
    payload = Inclamo::Provisioning::SitePagesPayload.new(JSON.generate(answer(account, pages, **)))
    Inclamo::Provisioning::SitePages.new(account.id, payload).call
    move_of(account).counts
  end

  def article_of(account, ref, host: 'example.com')
    Inclamo::SiteArticle.find_by!(account_id: account.id, host: host, ref: ref).article
  end

  def site_pages_path(account_id)
    "/inclamo/provisioning/accounts/#{account_id}/site-pages"
  end

  def hand_over(account, body, **)
    provisioning_call(:put, path: site_pages_path(account.is_a?(Account) ? account.id : account), body: body, **)
  end
end
