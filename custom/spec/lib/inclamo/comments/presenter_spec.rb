# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The records of the section as its calls answer them, held against their
# schemas in custom/swagger/inclamo.yml.
RSpec.describe Inclamo::Comments::Presenter do
  include MetaCommentsStubs

  let(:schemas) { YAML.load_file(Rails.root.join('custom/swagger/inclamo.yml')).dig('components', 'schemas') }
  let(:comment) { create(:inclamo_comment) }
  let(:post) { comment.post }

  around { |example| with_comments_on { example.run } }

  # The answer in JSON, whose fields are the schema's.
  def described(answer, schema)
    answer.as_json.tap { |body| expect(body.keys - schemas.fetch(schema).fetch('properties').keys).to eq([]) }
  end

  it 'answers an account with its inboxes and its state' do
    expect(described(described_class.account(post.comment_account), 'CommentAccount'))
      .to include('platform' => 'facebook', 'inbox_name' => 'Comments · Example Store', 'receiving' => true, 'unread_since' => nil)
  end

  it 'answers a post with what a person chose for it' do
    answer = -> { described(Inclamo::Comments::PostList.one(post), 'CommentPost') }
    expect(answer.call).to include('binding' => include('product' => nil, 'url' => nil, 'revision' => 0), 'counts' => include('received' => 1))

    user = create(:user, account: post.account, name: 'Alex Example')
    bind_publication(post.account, post.external_id, source_id: post.comment_account.external_id, product_gid: 'gid://shopify/Product/1', updated_by: user)
    post.reload
    # No store is connected, so nothing but the id is known of the product.
    expect(answer.call['binding']).to include('product' => include('id' => 'gid://shopify/Product/1', 'state' => 'unknown'),
                                              'updated_by' => { 'id' => user.id, 'name' => user.available_name })
  end

  it 'answers a comment with what is open and why the rest is not' do
    comment.update!(state: 'hidden', written_at: 8.days.ago)
    answer = described(described_class.comment(comment), 'Comment')

    expect(answer['actions']).to eq(%w[public_reply show like delete])
    expect(answer['refusals'].transform_values { |refusal| refusal['code'] })
      .to eq('private_message' => 'private_message_too_late', 'hide' => 'already_hidden', 'unlike' => 'not_liked')
    expect(answer['refusals'].values.pluck('message').join).not_to match(/translation missing/i)
  end

  it 'names the direct conversation of a private message that was sent' do
    expect(described_class.comment(comment)[:private_message]).to be_nil

    message = create(:message, account: comment.account)
    action = Inclamo::CommentAction.begin!(comment: comment, kind: 'private_message', product_id: 'gid://shopify/Product/1').done!(message: message)

    expect(described_class.private_message(comment.reload)).to include(state: 'sent', conversation_id: message.conversation.display_id)
    expect(described(described_class.action(action), 'CommentAction')).to include('kind' => 'private_message', 'outcome' => 'done')
  end
end
