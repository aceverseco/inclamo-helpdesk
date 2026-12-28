# frozen_string_literal: true

require Rails.root.join('custom/spec/support/meta_turn_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

# The AI service's part in shoppers' comments, the product bound to their post
# and the operator's limits. Every id, name and price is made up.
module CommentAgentStubs
  include AiServiceStubs

  PRODUCT = 'gid://shopify/Product/1'
  PRODUCT_URL = 'https://shop.example.com/products/winter-boots'
  LIMITS = { post_hour: 5, account_hour: 10, apart_seconds: 30, turns_hour: 50, turns_day: 100 }.freeze

  # Takes the turns given to the AI service; each is pushed to `told`.
  def stub_comment_turns(status: 202, body: '', told: [])
    stub_request(:post, "#{AiServiceStubs::AI_SERVICE_URL}/connections/conn-1/comment-turns").to_return do |request|
      told << JSON.parse(request.body)
      { status: status, body: body, headers: AiServiceStubs::AI_JSON_HEADERS }
    end
    told
  end

  # `variants`: [size, whether it can be bought], each at `price`; `more`: the
  # store has others besides.
  def stub_product(price: '99.0', most: price, variants: [['42', true], ['43', false]], more: false, **facts)
    amount = ->(value) { { amount: value, currencyCode: 'EUR' } }
    offered = variants.map { |size, sold| { availableForSale: sold, selectedOptions: [{ name: 'Size', value: size }] } }
    product = { id: PRODUCT, title: 'Winter boots', status: 'ACTIVE', isGiftCard: false, onlineStoreUrl: PRODUCT_URL,
                options: [{ name: 'Size', values: variants.map(&:first) }],
                priceRangeV2: { minVariantPrice: amount.call(price), maxVariantPrice: amount.call(most) },
                variants: { pageInfo: { hasNextPage: more }, nodes: offered } }
    stub_shopify(:product_offer, data: { product: product.merge(facts) })
  end

  # The product, or the address, that stands behind the post of the comments.
  def bind_product(account)
    create(:inclamo_shopify_connection, account: account)
    bind_publication(account, "#{MetaStubs::PAGE_ID}_#{MetaCommentStubs::POST}", product_gid: PRODUCT)
  end

  def bind_link(account, url)
    bind_publication(account, "#{MetaStubs::PAGE_ID}_#{MetaCommentStubs::POST}", url: url)
  end

  # `nil` as a limit leaves its part out; no limits at all: `limited(nil)`.
  def limited(limits = {}, &)
    given = limits && LIMITS.merge(limits).compact.map { |part| part.join('=') }.join(',')
    with_modified_env(Inclamo::Meta::CommentLimits::VARIABLE => given, &)
  end

  # As an administrator has it who wants replies to these kinds sent by themselves.
  def send_by_itself(setup, *kinds)
    kinds = Inclamo::Meta::Comments::CHOSEN if kinds.empty?
    setup.update!(modes: setup.modes.merge(kinds.index_with('automatic')))
  end

  # The offers of the store are remembered for a minute, in a memory of their own.
  def forget_offers
    forget_keys('inclamo:shopify:*:offer:*')
  end

  # Found first and deleted then: a scan of many keys passes over some when
  # others are deleted under it.
  def forget_keys(pattern)
    Redis::Alfred.with { |redis| redis.scan_each(match: pattern).to_a }.each { |key| Redis::Alfred.delete(key) }
  end
end

RSpec.configure { |config| config.include CommentAgentStubs }
