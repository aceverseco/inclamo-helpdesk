# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# Who the addresses of the Comments section answer (capability social-comments).
# What each of them does is the subject of its own spec.
RSpec.describe 'The addresses of the Comments section' do
  include MetaCommentsStubs

  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:root) { "/api/v1/accounts/#{account.id}/inclamo/comments" }

  addresses = [
    [:get, 'accounts'], [:patch, 'accounts/1'], [:post, 'accounts/1/recheck'], [:get, 'posts'], [:get, 'posts/1'], [:get, 'posts/1/conversations'],
    [:put, 'posts/1/product'], [:delete, 'posts/1/product'], [:get, 'products'], [:get, 'conversations/1/card'], [:post, 'items/1/hide'],
    [:delete, 'items/1/hide'], [:post, 'items/1/like'], [:delete, 'items/1/like'], [:delete, 'items/1'], [:post, 'items/1/private_message']
  ]
  of_administrators = [[:patch, 'accounts/1'], [:post, 'accounts/1/recheck']]

  # An address leaves this list with the part that answers it.
  not_built = [
    # The connected accounts.
    [:get, 'accounts'],
    [:patch, 'accounts/1'],
    [:post, 'accounts/1/recheck'],

    # The posts, their conversations and the card.
    [:get, 'posts'],
    [:get, 'posts/1'],
    [:get, 'posts/1/conversations'],
    [:get, 'conversations/1/card'],

    # The product of a post.
    [:get, 'products'],
    [:put, 'posts/1/product'],
    [:delete, 'posts/1/product'],

    # What is done with a comment.
    [:post, 'items/1/hide'],
    [:delete, 'items/1/hide'],
    [:post, 'items/1/like'],
    [:delete, 'items/1/like'],
    [:delete, 'items/1'],

    # The private message.
    [:post, 'items/1/private_message']
  ]

  def call(verb, path, user: agent)
    public_send(verb, "#{root}/#{path}", headers: user&.create_new_auth_token, as: :json)
    [response.status, response.parsed_body['error']]
  end

  around { |example| with_comments_on { example.run } }

  it 'answer 501 while a part is not built' do
    not_built.each { |verb, path| expect(call(verb, path, user: administrator)).to eq([501, 'not_implemented']), "#{verb} #{path}" }
  end

  it 'leave the accounts of comments to administrators' do
    of_administrators.each { |verb, path| expect(call(verb, path)).to eq([403, 'forbidden']), "#{verb} #{path}" }
    (addresses - of_administrators).each { |verb, path| expect(call(verb, path)).not_to eq([403, 'forbidden']), "#{verb} #{path}" }
  end

  it 'are not there where comments are not offered' do
    with_comments_on(INCLAMO_COMMENTS_TRIAL_ACCOUNTS: '0') do
      addresses.each { |verb, path| expect(call(verb, path, user: administrator)).to eq([404, 'comments_off']), "#{verb} #{path}" }
    end
    with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil, INCLAMO_COMMENTS_INSTAGRAM: nil) { expect(call(:get, 'accounts')).to eq([404, 'comments_off']) }
    with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { expect(call(:get, 'accounts')).not_to eq([404, 'comments_off']) }
  end

  it 'answer only a member of the account' do
    expect(call(:get, 'accounts', user: nil).first).to eq(401)
    expect(call(:get, 'accounts', user: create(:user, account: create(:account))).first).to eq(401)
  end

  # What every part finds its records with.
  describe 'the records a member may see' do
    let(:comment) { create(:inclamo_comment) }
    let(:account) { comment.account }

    after { Current.reset }

    def seen_by(user, id: comment.id)
      Current.account = account
      Current.user = user
      Current.account_user = user.account_users.find_by(account: account)
      Api::V1::Accounts::Inclamo::CommentsController.new.send(:find_comment!, id)
    end

    it "are an administrator's in the whole account and an agent's in their inboxes" do
      expect(seen_by(administrator)).to eq(comment)
      expect { seen_by(agent) }.to raise_error(ActiveRecord::RecordNotFound)

      create(:inbox_member, inbox: comment.thread.conversation.inbox, user: agent)
      expect(seen_by(User.find(agent.id))).to eq(comment)
      expect { seen_by(administrator, id: create(:inclamo_comment).id) }.to raise_error(ActiveRecord::RecordNotFound)
    end

    it 'are not those of a platform that is off' do
      with_comments_on(INCLAMO_COMMENTS_FACEBOOK: nil) { expect { seen_by(administrator) }.to raise_error(ActiveRecord::RecordNotFound) }
    end
  end
end
