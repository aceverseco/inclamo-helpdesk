# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The comment events of a Facebook Page, as Meta's webhook brings them
# (docs/behavior/social-comments/spec.md, "A comment is received once", "Only
# new comments open conversations", "Edits and deletions are followed").
RSpec.describe Inclamo::Comments::Receiving::Webhook do
  include MetaCommentsStubs
  include ActiveJob::TestHelper

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:post_id) { "#{page_id}_10" }
  let(:account) { create(:account) }
  let(:direct_inbox) { connect_page(account) }
  let!(:comment_account) do
    create(:inclamo_comment_account, account: account, external_id: page_id, direct_inbox: direct_inbox, started_at: 2.days.ago).tap do |record|
      Inclamo::Comments::Mapping.create_inbox!(record)
    end
  end
  let(:jamie) { { 'id' => '5000000000000001', 'name' => 'Jamie Example' } }
  let(:robin) { { 'id' => '5000000000000002', 'name' => 'Robin Example' } }
  let(:page) { { 'id' => page_id, 'name' => 'Example Store' } }

  around { |example| with_comments_on { example.run } }

  before do
    stub_graph(:get, post_id, { id: post_id, message: 'Our new desk lamp', created_time: 2.hours.ago.iso8601, status_type: 'added_photos',
                                permalink_url: 'https://www.facebook.com/example/posts/10', full_picture: 'https://cdn.example.com/lamp.jpg',
                                is_published: true })
  end

  def change(id, verb: 'add', text: 'How much is the lamp?', from: jamie, parent: post_id, at: 1.minute.ago, **more)
    { 'field' => 'feed', 'value' => {
      'item' => 'comment', 'verb' => verb, 'comment_id' => id, 'post_id' => post_id, 'parent_id' => parent, 'from' => from, 'message' => text,
      'created_time' => at.to_i, 'post' => { 'status_type' => 'added_photos', 'is_published' => true,
                                             'permalink_url' => 'https://www.facebook.com/example/posts/10' }
    }.compact.merge(more.stringify_keys) }
  end

  # The changes left to be tried again.
  def deliver(*changes)
    described_class.new('facebook', { 'id' => page_id, 'time' => Time.current.to_i, 'changes' => changes }).call
  end

  def comment(id)
    Inclamo::Comment.known('facebook', id)
  end

  def conversation_of(id)
    comment(id).thread.conversation
  end

  # What people see in the conversation, oldest first.
  def shown(conversation)
    conversation.messages.reorder(:created_at, :id).map { |message| [message.message_type, message.content] }
  end

  describe 'a new comment' do
    it "opens the commenter's conversation under its post, with the post's caption, link and preview" do
      expect(deliver(change('10_1'))).to be_empty

      conversation = conversation_of('10_1')
      expect(conversation).to have_attributes(inbox_id: comment_account.inbox_id, custom_attributes: { 'inclamo_channel' => 'facebook_comment' })
      expect(conversation.contact.name).to eq('Jamie Example')
      expect(conversation.messages.sole).to have_attributes(message_type: 'incoming', content: 'How much is the lamp?', source_id: '10_1',
                                                            sender: conversation.contact, created_at: be_within(2.seconds).of(1.minute.ago))
      expect(comment('10_1')).to have_attributes(message: conversation.messages.sole, state: 'visible', from_ad: false, parent_external_id: nil)
      expect(comment('10_1').post).to have_attributes(external_id: post_id, caption: 'Our new desk lamp', ad: false, media_type: 'added_photos',
                                                      permalink: 'https://www.facebook.com/example/posts/10',
                                                      preview_url: 'https://cdn.example.com/lamp.jpg', active_at: be_within(2.seconds).of(1.minute.ago))
    end

    it 'is held once however often it is delivered, and reads the post once' do
      3.times { deliver(change('10_1')) }
      deliver(change('10_2', text: 'And in black?'))

      expect(Inclamo::Comment.count).to eq(2)
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'How much is the lamp?'], ['incoming', 'And in black?']])
      expect(a_request(:get, %r{/#{post_id}\?})).to have_been_made.once
    end

    it 'stands after another of the same second, since Meta tells no more' do
      at = 1.minute.ago
      deliver(change('10_1', at: at), change('10_2', text: 'And in black?', at: at), change('10_3', text: 'And in white?', at: at))

      expect(conversation_of('10_1').messages.reorder(created_at: :desc).pluck(:content)).to eq(['And in white?', 'And in black?', 'How much is the lamp?'])
    end

    it 'is written once when another process writes it between the check and the lock' do
      deliver(change('10_1'))
      held = comment('10_1')
      allow(Inclamo::Comment).to receive(:known).and_return(nil, nil, held)

      expect(deliver(change('10_1'))).to be_empty
      expect(Inclamo::Comment.count).to eq(1)
      expect(Message.count).to eq(1)
    end

    it "takes the contact of the Page's direct inbox with the same id" do
      known = create(:contact, account: account, name: 'Known in Messenger')
      ContactInbox.create!(contact: known, inbox: direct_inbox, source_id: jamie['id'])

      deliver(change('10_1'))

      expect(conversation_of('10_1').contact).to eq(known)
    end

    it 'opens a resolved conversation again' do
      deliver(change('10_1'))
      conversation_of('10_1').resolved!

      deliver(change('10_2'))

      expect(conversation_of('10_1').reload).to be_open
    end

    it 'is shown also when the post cannot be read, whose caption then comes with the next comment' do
      stub_graph(:get, post_id, graph_error(100, subcode: 33), status: 400)
      deliver(change('10_1'))
      expect(comment('10_1').post).to have_attributes(caption: nil, permalink: 'https://www.facebook.com/example/posts/10')
      expect(conversation_of('10_1').messages.count).to eq(1)

      stub_graph(:get, post_id, { id: post_id, message: 'Our new desk lamp', created_time: 2.hours.ago.iso8601 })
      deliver(change('10_2'))
      expect(comment('10_1').post.reload.caption).to eq('Our new desk lamp')
    end

    it 'without a text says what it holds' do
      account.update!(locale: 'uk')
      deliver(change('10_1', text: nil, photo: 'https://cdn.example.com/photo.jpg'), change('10_2', text: nil))

      expect(shown(conversation_of('10_1')).map(&:last)).to match(
        [a_string_starting_with('Цей коментар містить фото'), a_string_starting_with('Цей коментар не має тексту')]
      )
      expect(comment('10_1').attachment_type).to eq('photo')
    end

    it 'under an ad that was never a post is marked as one' do
      stub_graph(:get, post_id, { id: post_id, message: 'Lamps on sale', created_time: 2.hours.ago.iso8601, is_published: false })

      deliver(change('10_1', ad_id: '2000000000000001'))

      expect(comment('10_1')).to have_attributes(from_ad: true, ad_id: '2000000000000001')
      expect(comment('10_1').post.ad).to be(true)
    end

    it 'keeps its text and author out of the log' do
      logged = []
      %i[info warn error debug].each { |level| allow(Rails.logger).to receive(level) { |line = nil, &block| logged << (line || block&.call).to_s } }

      deliver(change('10_1'))

      ours = logged.grep(/inclamo comments/)
      expect(ours).to include(a_string_matching(/\A\[inclamo comments\] facebook comment 10_1 received by webhook, 6\d s after it was written\z/))
      expect(ours.join).not_to match(/lamp|Jamie|#{MetaCommentsStubs::PAGE_TOKEN}/)
    end
  end

  describe 'the start' do
    it 'only counts a comment written before comments were turned on, without its text and author' do
      comment_account.update!(started_at: 1.hour.ago)

      deliver(change('10_1', at: 2.hours.ago), change('10_2', from: robin, at: 5.minutes.ago))

      expect(comment('10_1')).to have_attributes(counted_only?: true, text: nil, author_id: nil, author_name: nil, message_id: nil)
      expect(Conversation.sole).to eq(conversation_of('10_2'))
    end

    it 'only counts a comment first read more than a day after it was written' do
      deliver(change('10_1', at: 25.hours.ago))

      expect(comment('10_1')).to be_counted_only
      expect(Conversation.count).to eq(0)
    end
  end

  describe "a comment under somebody else's" do
    it "goes to its author's conversation and names the conversation of the one it answers" do
      deliver(change('10_1', at: 3.minutes.ago), change('10_2', from: robin, parent: '10_1', text: 'I want to know too'))

      conversation = conversation_of('10_2')
      expect(conversation).not_to eq(conversation_of('10_1'))
      expect(shown(conversation)).to eq([['activity', "The next comment answers a comment from conversation ##{conversation_of('10_1').display_id}"],
                                         ['incoming', 'I want to know too']])
      expect(comment('10_2').parent_external_id).to eq('10_1')
    end

    it 'is quoted when both are in one conversation' do
      deliver(change('10_1', at: 3.minutes.ago), change('10_2', parent: '10_1', text: 'Anybody?'))

      expect(comment('10_2').message.content_attributes).to include(
        'in_reply_to' => comment('10_1').message_id, 'inclamo_comment_id' => comment('10_2').id
      )
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'How much is the lamp?'], ['incoming', 'Anybody?']])
    end

    it "shows the store's own comment it answers" do
      deliver(change('10_1', from: page, text: 'Ask us anything', at: 3.minutes.ago), change('10_2', parent: '10_1', text: 'Is it bright?'))

      expect(shown(conversation_of('10_2'))).to eq(
        [['activity', "The next comment answers the store's comment “Ask us anything”"], ['incoming', 'Is it bright?']]
      )
    end

    it 'brings the comment it answers when no event did, and is shown without it when that cannot be read' do
      stub_graph(:get, '10_1', facebook_comment(id: '10_1', created_time: 5.minutes.ago.iso8601))
      stub_graph(:get, '10_8', graph_error(100, subcode: 33), status: 400)

      deliver(change('10_2', from: robin, parent: '10_1', text: 'Me too', at: 2.minutes.ago),
              change('10_9', from: robin, parent: '10_8', text: 'And me'))

      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'How much is the lamp?']])
      expect(shown(conversation_of('10_9')).last(2)).to eq(
        [['activity', 'The next comment answers another comment under this post'], ['incoming', 'And me']]
      )
    end
  end

  describe "the store's own comments" do
    let(:user) { create(:user, account: account) }

    def reply_from_helpdesk(text, to: '10_1')
      answered = comment(to)
      message = create(:message, account: account, inbox: answered.message.inbox, conversation: conversation_of(to), message_type: :outgoing, content: text,
                                 sender: user)
      Inclamo::CommentAction.begin!(comment: answered, kind: 'public_reply', user: user, message: message, content: text)
    end

    it "shows a reply written in Facebook's app as the team's in the commenter's conversation" do
      deliver(change('10_1', at: 3.minutes.ago), change('10_2', from: page, parent: '10_1', text: 'It is {{ 49 }} pounds'))

      message = comment('10_2').message
      expect(message).to have_attributes(message_type: 'outgoing', content: 'It is {{ 49 }} pounds', conversation: conversation_of('10_1'), sender: nil,
                                         status: 'delivered', source_id: '10_2')
      expect(message.content_attributes).to include('external_echo' => true, 'in_reply_to' => comment('10_1').message_id)
      expect(comment('10_2')).to have_attributes(own: true, thread: comment('10_1').thread)
      expect(comment('10_1').reload.reply_external_id).to eq('10_2')
      expect(conversation_of('10_1').messages.incoming.count).to eq(1)
    end

    it 'opens no conversation for a comment of the store that answers nobody' do
      deliver(change('10_1', from: page, text: 'Free delivery today'))

      expect(comment('10_1')).to have_attributes(own: true, thread_id: nil, message_id: nil)
      expect([Conversation.count, Message.count]).to eq([0, 0])
    end

    it 'knows a reply the helpdesk published, and shows it once' do
      deliver(change('10_1', at: 3.minutes.ago))
      action = reply_from_helpdesk('It is 49 pounds').done!(external_id: '10_2')

      deliver(change('10_2', from: page, parent: '10_1', text: 'It is 49 pounds'))

      expect(comment('10_2')).to have_attributes(own: true, message: action.message, thread: comment('10_1').thread)
      expect(conversation_of('10_1').messages.outgoing.sole).to eq(action.message)
    end

    it 'settles a reply whose answer was lost, and its message is sent after all' do
      deliver(change('10_1', at: 3.minutes.ago))
      action = reply_from_helpdesk('It is 49 pounds').failed!(Inclamo::Comments::Error::Timeout.new)
      Messages::StatusUpdateService.new(action.message, 'failed', 'No answer').perform

      deliver(change('10_2', from: page, parent: '10_1', text: 'It is 49 pounds'))

      expect(action.reload).to have_attributes(outcome: 'done', external_id: '10_2')
      expect(action.message.reload).to have_attributes(status: 'sent', external_error: nil, source_id: '10_2')
      expect(comment('10_1').reload.reply_external_id).to eq('10_2')
      expect(conversation_of('10_1').messages.outgoing.count).to eq(1)
    end

    it 'waits when it may be a reply still on its way' do
      deliver(change('10_1', at: 3.minutes.ago))
      action = reply_from_helpdesk('It is 49 pounds: https://example.com/lamp')
      echo = change('10_2', from: page, parent: '10_1', text: 'It is 49 pounds: example.com/lamp')

      expect(deliver(echo)).to eq([echo])
      expect(comment('10_2')).to be_nil

      action.done!(external_id: '10_2')
      expect(deliver(echo)).to be_empty
      expect(comment('10_2').message).to eq(action.message)
    end

    it 'waits for the comment it answers when the platform does not answer' do
      stub_graph(:get, '10_1', {}, status: 503)
      echo = change('10_2', from: page, parent: '10_1', text: 'Yes')
      expect(deliver(echo)).to eq([echo])

      stub_graph(:get, '10_1', facebook_comment(id: '10_1', created_time: 5.minutes.ago.iso8601))
      expect(deliver(echo)).to be_empty
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'How much is the lamp?'], %w[outgoing Yes]])
    end
  end

  describe 'an edit' do
    it 'shows the new text with a mark, without a translation of the old one' do
      deliver(change('10_1'))
      comment('10_1').message.update!(translations: { 'uk' => 'Скільки коштує лампа?' })

      deliver(change('10_1', verb: 'edited', text: 'How much is the big lamp?'))

      expect(comment('10_1')).to have_attributes(text: 'How much is the big lamp?', edited_at: be_present)
      expect(comment('10_1').message).to have_attributes(content: "How much is the big lamp?\n\n(Edited)", translations: nil, source_id: '10_1')
      expect(Message.count).to eq(1)
    end

    it 'is no edit when only the white space differs' do
      deliver(change('10_1'), change('10_1', verb: 'edited', text: "How much  is the lamp?\n"))

      expect(comment('10_1')).to have_attributes(text: 'How much is the lamp?', edited_at: nil)
    end

    it 'of a comment the helpdesk does not hold has the comment read' do
      stub_graph(:get, '10_1', facebook_comment(id: '10_1', text: 'New words', created_time: 10.minutes.ago.iso8601))
      stub_graph(:get, '10_2', graph_error(100, subcode: 33), status: 400)

      expect(deliver(change('10_1', verb: 'edited', text: 'New words'), change('10_2', verb: 'edited'))).to be_empty

      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'New words']])
      expect(comment('10_2')).to be_nil
    end
  end

  it 'follows a comment that is hidden and shown again, and settles the action whose answer was lost' do
    deliver(change('10_1'))
    action = Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'hide').failed!(Inclamo::Comments::Error::Timeout.new)

    deliver(change('10_1', verb: 'hide', text: nil))
    expect(comment('10_1')).to have_attributes(state: 'hidden', text: 'How much is the lamp?')
    expect(action.reload.outcome).to eq('done')

    deliver(change('10_1', verb: 'unhide', text: nil))
    expect(comment('10_1').state).to eq('visible')
  end

  describe 'a deletion' do
    before { deliver(change('10_1')) }

    it 'by its author erases the text from the table and the message, with what Chatwoot made of it' do
      comment('10_1').message.update!(translations: { 'uk' => 'Скільки коштує лампа?' })

      deliver(change('10_1', verb: 'remove', text: nil))

      expect(comment('10_1')).to have_attributes(state: 'deleted_by_author', text: nil)
      message = comment('10_1').message
      expect(message).to have_attributes(content: 'Comment deleted', processed_message_content: 'Comment deleted', deleted: true, translations: nil)
      expect(Message.where('content ILIKE :said OR content_attributes::text ILIKE :said', said: '%lamp%')).to be_empty
    end

    it 'is final for a late delivery of the comment' do
      deliver(change('10_1', verb: 'remove', text: nil), change('10_1'), change('10_1', verb: 'edited', text: 'Again'))

      expect(comment('10_1')).to have_attributes(state: 'deleted_by_author', text: nil)
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'Comment deleted']])
    end

    it 'by the store from the helpdesk keeps the text with a mark, also when the event comes before the answer' do
      Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'delete')

      deliver(change('10_1', verb: 'remove', text: nil))

      expect(comment('10_1')).to have_attributes(state: 'deleted_by_store', text: 'How much is the lamp?')
      expect(comment('10_1').message.content).to eq("How much is the lamp?\n\n(Deleted by the store)")
      expect(comment('10_1').actions.sole.outcome).to eq('done')
    end

    it "after a refused deletion in the helpdesk is the author's" do
      Inclamo::CommentAction.begin!(comment: comment('10_1'), kind: 'delete').failed!(Inclamo::Comments::Error::Refused.new(code: 100))

      deliver(change('10_1', verb: 'remove', text: nil))

      expect(comment('10_1').state).to eq('deleted_by_author')
    end

    it "of the store's reply marks it, and leaves one deleted in the helpdesk as Chatwoot does" do
      deliver(change('10_2', from: page, parent: '10_1', text: 'It is 49'), change('10_3', from: page, parent: '10_1', text: 'Sorry, 59'))
      comment('10_3').message.update!(content: 'This message was deleted', content_attributes: { deleted: true })

      deliver(change('10_2', from: page, verb: 'remove', text: nil), change('10_3', from: page, verb: 'remove', text: nil))

      expect(comment('10_2')).to have_attributes(state: 'deleted_by_store', text: 'It is 49')
      expect(comment('10_2').message.content).to eq("It is 49\n\n(Deleted by the store)")
      expect(comment('10_3').message.content).to eq('This message was deleted')
      expect(comment('10_1').reload.reply_external_id).to be_nil
    end

    it 'of a comment the helpdesk does not hold keeps its late event from bringing it' do
      expect(deliver(change('10_7', verb: 'remove', text: nil))).to be_empty
      expect(deliver(change('10_7'))).to be_empty

      expect(comment('10_7')).to be_nil
      expect(Conversation.count).to eq(1)
    ensure
      Redis::Alfred.delete('inclamo:comments:removed:facebook:10_7')
    end

    it 'that comes beside an edit leaves no text, whichever of them read the comment first' do
      # The edit read the comment before the deletion was written.
      read = comment('10_1')
      deliver(change('10_1', verb: 'remove', text: nil))

      edited = Inclamo::Comments::Remote::Comment.new(external_id: '10_1', text: 'My number is 07700 900999')
      Inclamo::Comments::Receiving::Follow.seen(read, edited)

      expect(comment('10_1')).to have_attributes(state: 'deleted_by_author', text: nil)
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'Comment deleted']])
    end
  end

  # A post may belong to two connected accounts, and both may be told of its comments.
  describe 'the comments of another store of the installation' do
    let(:other_id) { '100000000000002' }
    let!(:other) { create(:inclamo_comment_account, :with_inbox, external_id: other_id, direct_inbox: connect_page(create(:account), page_id: other_id)) }

    def deliver_to_other(*changes)
      described_class.new('facebook', { 'id' => other_id, 'time' => Time.current.to_i, 'changes' => changes }).call
    end

    it "are neither changed nor deleted by its events, and its replies stay out of the first store's conversation" do
      deliver(change('10_1'))
      stub_graph(:get, '10_1', facebook_comment(id: '10_1', created_time: 5.minutes.ago.iso8601))

      deliver_to_other(change('10_1'), change('10_1', verb: 'edited', text: 'Other words'), change('10_1', verb: 'remove', text: nil),
                       change('10_2', from: { 'id' => other_id, 'name' => 'Other Store' }, parent: '10_1', text: 'Buy it from us'))

      expect(comment('10_1')).to have_attributes(state: 'visible', text: 'How much is the lamp?', account: account)
      expect(shown(conversation_of('10_1'))).to eq([['incoming', 'How much is the lamp?']])
      expect(comment('10_2')).to have_attributes(account: other.account, own: true, thread: nil)
    ensure
      Redis::Alfred.delete('inclamo:comments:removed:facebook:10_1')
    end
  end

  # The comment is still public, so the platform goes on telling about it.
  it 'does not bring back a commenter whose contact was deleted' do
    deliver(change('10_1'), change('10_3', from: page, parent: '10_1', text: 'It is 49, Jamie'))
    contact = conversation_of('10_1').contact

    perform_enqueued_jobs(only: [ActiveRecord::DestroyAssociationAsyncJob, DeleteObjectJob]) { contact.destroy! }
    expect(comment('10_1')).to have_attributes(thread: nil, text: nil, author_id: nil, author_name: nil, post: be_present)

    travel(6.minutes)
    deliver(change('10_1'), change('10_1', verb: 'edited', text: 'Other words'))
    stub_graph(:get, "#{page_id}/published_posts", { data: [{ id: post_id, created_time: 2.hours.ago.iso8601, updated_time: 2.minutes.ago.iso8601 }] })
    stub_graph(:get, "#{post_id}/comments", { data: [
                 facebook_comment(id: '10_1', created_time: 7.minutes.ago.iso8601),
                 facebook_comment(id: '10_3', from: { id: page_id, name: 'Example Store' }, parent: { id: '10_1' }, created_time: 7.minutes.ago.iso8601)
               ] })
    2.times { Inclamo::Comments::Receiving::Poll.new(comment_account.reload).call }

    expect([Conversation.count, Message.count, Contact.where(name: 'Jamie Example').count, Inclamo::CommentThread.count]).to eq([0, 0, 0, 0])
    expect(Inclamo::Comment.where.not(text: nil)).to be_empty
    expect(comment('10_1').counted_only?).to be(true)
  end

  it 'does not bring back the text of a conversation somebody deleted' do
    deliver(change('10_1'))
    conversation_of('10_1').destroy!

    deliver(change('10_1'), change('10_1', verb: 'edited', text: 'Other words'))

    expect(comment('10_1').text).to be_nil
    expect(Conversation.count).to eq(0)
  end

  it 'asks the platform who wrote a comment that came without its author, and shows none it cannot tell from its own' do
    stub_graph(:get, '10_1', facebook_comment(id: '10_1', created_time: 1.minute.ago.iso8601))
    stub_graph(:get, '10_2', facebook_comment(id: '10_2', created_time: 1.minute.ago.iso8601, from: nil))

    expect(deliver(change('10_1', from: nil), change('10_2', from: nil))).to be_empty

    expect(conversation_of('10_1').contact.name).to eq('Jamie Example')
    expect(comment('10_2')).to be_nil
  end

  it 'counts and drops the events of an account whose comments are not received' do
    comment_account.update!(enabled: false)

    expect(deliver(change('10_1'), change('10_2'))).to be_empty

    expect(comment_account.reload.dropped_events).to eq(2)
    expect(Inclamo::Comment.count).to eq(0)
  end

  it 'leaves the verbs that say nothing about a comment, and an event without ids' do
    expect(deliver(change('10_1', verb: 'mute'), change(''))).to be_empty
    expect(Inclamo::Comment.count).to eq(0)
  end
end
