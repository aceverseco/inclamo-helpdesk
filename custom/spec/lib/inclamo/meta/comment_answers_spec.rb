# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

RSpec.describe Inclamo::Meta::CommentActions do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create_page_inbox(account, members: [agent]) }
  let(:setup) { set_up_comments(inbox) }

  around { |example| offering_comments { example.run } }

  before do
    use_facebook_app
    stub_grants
    stub_request(:post, %r{/1001_1/comments}).to_return(status: 200, body: { id: '1001_900' }.to_json)
  end

  after { Current.reset }

  def waiting
    setup.comments.waiting.order(:external_id).pluck(:external_id)
  end

  def reply
    Current.account = account
    described_class.new(stored_comment(setup, '1001_1'), user: agent, deadline: Inclamo::Meta::Deadline.new(12)).reply('Yes', 'first')
  end

  it 'leaves a question waiting that was read only after the reply was sent' do
    take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', text: 'Which sizes?', at: MetaCommentStubs::WRITTEN_AT + 1.minute))
    reply
    expect(waiting).to eq([])

    take_comments(setup, remote_comment('1001_3', text: 'And in brown?', at: 30.seconds.ago))
    expect(waiting).to eq(['1001_3'])
    take_comments(setup, remote_comment('1001_900', by: MetaCommentStubs::STORE, text: 'Yes', at: Time.current, parent_id: '1001_1',
                                                    parent_author_id: MetaCommentStubs::ALICE.first),
                  remote_comment('1001_3', text: 'And in brown?', at: 30.seconds.ago))
    expect(waiting).to eq(['1001_3'])
  end

  it 'leaves one waiting that came in while the reply was on its way' do
    take_comments(setup, remote_comment('1001_1'))
    stub_request(:post, %r{/1001_1/comments}).to_return do
      take_comments(setup, remote_comment('1001_3', text: 'And in brown?', at: 30.seconds.ago))
      { status: 200, body: { id: '1001_900' }.to_json }
    end
    reply
    expect(waiting).to eq(['1001_3'])
  end

  it 'puts a thread where its last comment that is still there belongs' do
    at = MetaCommentStubs::WRITTEN_AT
    take_comments(setup, remote_comment('1001_1'), remote_comment('1001_2', at: at + 3.days), remote_comment('1001_3', by: MetaCommentStubs::BOB, at: at + 1.day))
    Inclamo::Meta::CommentIntake.new(setup).remove('1001_2', at: Time.current)
    expect(setup.threads.order(last_comment_at: :desc).pluck(:author_name, :last_comment_at)).to eq([['Bob', at + 1.day], ['Alice', at]])
  end
end
