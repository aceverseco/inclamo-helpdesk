# frozen_string_literal: true

require_relative 'meta_comments_stubs'

# A commenter under a post of a connected Page, or of its Instagram account
# with `let(:platform) { 'instagram' }`, and a member who answers them
# (capability social-comments). Every id, name and text is made up.
RSpec.shared_context 'with a comment on a connected Page' do
  include MetaCommentsStubs

  around { |example| with_comments_on { example.run } }

  let(:platform) { 'facebook' }
  let(:account) { create(:account) }
  let(:page_inbox) { connect_page(account) }
  let(:store) do
    traits = platform == 'instagram' ? %i[instagram with_inbox] : %i[with_inbox]
    create(:inclamo_comment_account, *traits, account: account, direct_inbox: page_inbox,
                                              external_id: platform == 'instagram' ? MetaCommentsStubs::INSTAGRAM_ID : MetaCommentsStubs::PAGE_ID)
  end
  let(:commented_post) { create(:inclamo_comment_post, comment_account: store) }
  let(:commenter_id) { '5000000000000001' }
  let(:thread) { create(:inclamo_comment_thread, commented_post: commented_post, commenter_id: commenter_id) }
  let(:conversation) { thread.conversation }
  let(:comment) { create(:inclamo_comment, thread: thread, external_id: '18000000000000001', message: said('How much is the lamp?')) }
  let(:agent) do
    create(:user, account: account, role: :agent).tap { |user| create(:inbox_member, inbox: store.inbox, user: user) }
  end

  # The message of a comment in the thread's conversation.
  def said(text)
    create(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :incoming, sender: conversation.contact,
                     content: text)
  end

  # A message the team or something automatic writes there.
  def written(text = 'It is 49 pounds', sender: agent, **attributes)
    build(:message, account: account, inbox: conversation.inbox, conversation: conversation, message_type: :outgoing, content: text, **attributes)
      .tap { |message| message.sender = sender }.tap(&:save!)
  end

  def answer(message)
    SendReplyJob.perform_now(message.id)
    message.reload
  end

  # A stub that never answers, as a lost answer looks to the client.
  def stub_graph_silence(method, path)
    stub_request(method, %r{\A#{Regexp.escape("#{MetaCommentsStubs::GRAPH}/#{MetaCommentsStubs::GRAPH_VERSION}/#{path}")}\?}).to_timeout
  end
end
