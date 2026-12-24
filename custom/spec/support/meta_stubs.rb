# frozen_string_literal: true

# Facebook Pages connected without a call to Facebook, and Graph's listings
# as the specs of the published posts and Reels see them. Every id, name and
# text is made up.
module MetaStubs
  GRAPH = 'https://graph.facebook.com/v25.0'
  PAGE_ID = '100000000000001'
  INSTAGRAM_ID = '17840000000000001'
  PAGE_TOKEN = 'page-token-for-specs'

  # The inbox of a connected Page; with `instagram_id`, of its Instagram account too.
  def create_page_inbox(account, page_id: PAGE_ID, instagram_id: nil, token: PAGE_TOKEN, name: 'Example Boots', members: [])
    allow(Facebook::Messenger::Subscriptions).to receive(:subscribe).and_return(true)
    channel = Channel::FacebookPage.create!(account: account, page_id: page_id, instagram_id: instagram_id,
                                            page_access_token: token, user_access_token: 'user-token-for-specs')
    Inbox.create!(account: account, channel: channel, name: name).tap do |inbox|
      members.each { |user| create(:inbox_member, inbox: inbox, user: user) }
    end
  end

  def meta_fixture(name)
    JSON.parse(Rails.root.join('custom/spec/fixtures/meta', "#{name}.json").read)
  end

  # Answers a listing's page: `after` is the cursor asked for, nil the first page.
  def stub_meta(path, answer = { data: [] }, after: nil, status: 200)
    stub_request(:get, %r{\A#{Regexp.escape("#{GRAPH}/#{path}")}\?})
      .with { |request| request.uri.query_values['after'] == after }
      .to_return(status: status, body: answer.is_a?(String) ? answer : answer.to_json)
  end

  def stub_meta_error(path, code, subcode: nil, status: 400, after: nil)
    error = { message: "Refused for specs with #{PAGE_TOKEN}", type: 'OAuthException', code: code, error_subcode: subcode, fbtrace_id: 'TRACE' }.compact
    stub_meta(path, { error: error }, after: after, status: status)
  end

  # The example Page: two pages of posts and one of Reels; and its Instagram account.
  def stub_example_page
    stub_meta("#{PAGE_ID}/published_posts", meta_fixture('page_posts'))
    stub_meta("#{PAGE_ID}/published_posts", meta_fixture('page_posts_second'), after: 'POSTS2')
    stub_meta("#{PAGE_ID}/video_reels", meta_fixture('page_reels'))
  end

  def stub_example_instagram
    stub_meta("#{INSTAGRAM_ID}/media", meta_fixture('instagram_media'))
  end

  # A page of `ids` as posts, an hour apart, the first at `newest`.
  def meta_posts(ids, newest:, after: nil, page_id: PAGE_ID)
    data = ids.each_with_index.map do |id, index|
      { id: "#{page_id}_#{id}", message: "Post #{id}", created_time: (newest - index.hours).strftime('%Y-%m-%dT%H:%M:%S+0000'),
        permalink_url: "https://www.facebook.com/#{page_id}/posts/#{id}" }
    end
    { data: data, paging: meta_paging(after) }
  end

  def meta_paging(after)
    { cursors: { before: 'BEFORE', after: after || 'END' }, next: (after && "#{GRAPH}/next?access_token=#{PAGE_TOKEN}&after=#{after}") }.compact
  end

  def bind_publication(account, publication_id, source_id: PAGE_ID, network: 'facebook', **choice)
    Inclamo::MetaPostBinding.create!(account: account, network: network, source_id: source_id, publication_id: publication_id, revision: 1, **choice)
  end

  # The ref the gallery gives for a publication.
  def publication_ref(account, publication_id, source_id: PAGE_ID, network: 'facebook')
    source = Inclamo::Meta::Source.new(network: network, external_id: source_id)
    Inclamo::Meta::PublicationRef.issue(account.id, Inclamo::Meta::Publication.new(source: source, id: publication_id))
  end

  def meta_calls
    a_request(:get, %r{\A#{Regexp.escape(GRAPH)}/})
  end
end

RSpec.configure { |config| config.include MetaStubs }
