# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_comments_stubs')

# What a Page sends this installation's app, as Meta keeps it: reading answers
# the fields it has now, a change replaces them, and leaving `feed` out of the
# answer to a change is what a Page that did not take it looks like. `sent`
# holds the field lists asked for.
#
#   include PageSubscriptionStub
#   page = stub_page_subscription
#   page.fields # => what the Page sends now
module PageSubscriptionStub
  MESSAGES = %w[messages messaging_postbacks].freeze

  Page = Struct.new(:fields, :sent, :reads, keyword_init: true)

  def stub_page_subscription(page_id: MetaCommentsStubs::PAGE_ID, fields: MESSAGES, takes_feed: true)
    page = Page.new(fields: fields, sent: [], reads: 0)
    address = %r{\A#{MetaCommentsStubs::GRAPH}/#{MetaCommentsStubs::GRAPH_VERSION}/#{page_id}/subscribed_apps\?}
    stub_request(:get, address).to_return do
      page.reads += 1
      { status: 200, body: { data: [{ id: MetaCommentsStubs::META_APP_ID, subscribed_fields: page.fields }] }.to_json }
    end
    stub_request(:post, address).to_return do |request|
      asked = URI.decode_www_form(request.body.to_s).to_h.fetch('subscribed_fields').split(',')
      page.sent << asked
      page.fields = takes_feed ? asked : asked - ['feed']
      { status: 200, body: '{"success":true}' }
    end
    page
  end

  # Meta answers every question about the Page's subscription with this error;
  # answers the list of the requests it refused.
  def refuse_page_subscription(code, page_id: MetaCommentsStubs::PAGE_ID, status: 403, **error)
    [].tap { |refused| stub_graph(:any, "#{page_id}/subscribed_apps", graph_error(code, **error), status: status, seen: refused) }
  end

  # The name of the Page's Instagram account.
  def stub_instagram_name(name = 'example.store', instagram_id: MetaCommentsStubs::INSTAGRAM_ID)
    stub_graph(:get, instagram_id, { id: instagram_id, username: name })
  end
end
