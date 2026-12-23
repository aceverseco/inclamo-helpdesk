# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/connected_comments')

# What a member does with a comment beside answering it, and Chatwoot's Delete
# of a published reply (capability social-comments).
RSpec.describe 'The actions on a comment' do
  include_context 'with a comment on a connected Page'

  let(:root) { "/api/v1/accounts/#{account.id}/inclamo/comments/items" }
  let(:seen) { [] }
  let(:actions) { Inclamo::CommentAction.order(:id) }

  def call(verb, path = nil, id: comment.id, user: agent)
    public_send(verb, [root, id, path].compact.join('/'), headers: user.create_new_auth_token, as: :json)
    response.parsed_body
  end

  def succeeds(verb, path)
    stub_graph(verb, path, { success: true }, seen: seen)
  end

  describe 'on Facebook' do
    it 'hides a comment and shows it again, and keeps who did it' do
      succeeds(:post, comment.external_id)

      expect(call(:post, 'hide')).to include('comment' => include('id' => comment.id, 'state' => 'hidden', 'actions' => include('show')),
                                             'action' => include('kind' => 'hide', 'outcome' => 'done'))
      expect(response).to have_http_status(:ok)
      expect(call(:delete, 'hide')['comment']).to include('state' => 'visible')
      expect(seen.map { |request| graph_form(request) }).to eq([{ 'is_hidden' => 'true' }, { 'is_hidden' => 'false' }])
      expect(actions.map { |one| [one.kind, one.outcome, one.user, one.settled_at.present?] }).to eq([['hide', 'done', agent, true], ['show', 'done', agent, true]])
    end

    it 'likes a comment and takes the like back' do
      succeeds(:post, "#{comment.external_id}/likes")
      succeeds(:delete, "#{comment.external_id}/likes")

      expect(call(:post, 'like')['comment']).to include('liked' => true)
      expect(call(:delete, 'like')['comment']).to include('liked' => false)
      expect(seen.map(&:method)).to eq(%i[post delete])
    end

    it "deletes a commenter's comment and keeps its text with the mark" do
      succeeds(:delete, comment.external_id)

      expect(call(:delete)['comment']).to include('state' => 'deleted_by_store', 'text' => 'How much is the lamp?', 'actions' => [])
      expect(comment.message.reload.content).to eq("How much is the lamp?\n\n(Deleted by the store)")
    end
  end

  describe 'on Instagram' do
    let(:platform) { 'instagram' }

    it 'hides, likes and deletes by its own calls' do
      succeeds(:post, comment.external_id)
      succeeds(:post, "#{store.external_id}/likes")
      succeeds(:delete, comment.external_id)

      expect(call(:post, 'hide')['comment']).to include('state' => 'hidden')
      expect(call(:post, 'like')['comment']).to include('liked' => true)
      expect(call(:delete)['comment']).to include('state' => 'deleted_by_store')
      expect(seen.map { |request| graph_query(request).slice('hide', 'comment_id') }).to eq([{ 'hide' => 'true' }, { 'comment_id' => comment.external_id }, {}])
    end
  end

  describe 'an action that is not done' do
    it "is answered with the platform's reason, kept as refused, and may be tried again" do
      stub_graph(:post, comment.external_id, graph_error(100, message: 'Not now for specs'), status: 400)

      expect(call(:post, 'hide')).to include('error' => 'platform_refused', 'message' => be_present, 'reason' => 'Not now for specs')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(comment.reload.state).to eq('visible')
      expect(actions.last).to have_attributes(outcome: 'refused', error_code: '100', error_reason: 'Not now for specs')

      succeeds(:post, comment.external_id)
      call(:post, 'hide')
      expect(response).to have_http_status(:ok)
    end

    it 'has an unknown outcome when the platform does not answer' do
      stub_graph_silence(:post, comment.external_id)

      expect(call(:post, 'hide')['error']).to eq('outcome_unknown')
      expect(response).to have_http_status(:bad_gateway)
      expect(actions.last.outcome).to eq('unknown')
      expect(comment.reload.state).to eq('visible')
    end

    # Nothing is stubbed: a call to the platform would fail the example.
    it "is refused before the platform is called when the comment's state does not allow it" do
      own = create(:inclamo_comment, :own, thread: thread)
      gone = create(:inclamo_comment, thread: thread, state: 'deleted_by_author')

      expect(call(:delete, 'hide')['error']).to eq('not_hidden')
      expect(call(:delete, 'like')['error']).to eq('not_liked')
      expect(call(:post, 'like', id: own.id)['error']).to eq('own_comment')
      expect(call(:delete, id: gone.id)['error']).to eq('comment_deleted')
      expect(actions).to be_empty
    end

    it 'is refused while comments of the account are off or its Page is gone' do
      store.update!(enabled: false)
      expect(call(:post, 'hide')['error']).to eq('not_receiving')
      comment
      page_inbox.destroy!
      expect(call(:post, 'hide')['error']).to eq('page_not_connected')
      expect(actions).to be_empty
    end
  end

  it 'is open to the members of the comments inbox and to administrators' do
    succeeds(:post, comment.external_id)
    outsider = create(:user, account: account, role: :agent)
    counted = create(:inclamo_comment, :counted_only, post: commented_post)

    [[:post, 'hide'], [:delete, 'hide'], [:post, 'like'], [:delete, 'like'], [:delete, nil], [:post, 'private_message']].each do |verb, path|
      call(verb, path, user: outsider)
      expect(response).to have_http_status(:not_found), "#{verb} #{path}"
      call(verb, path, id: counted.id)
      expect(response).to have_http_status(:not_found), "#{verb} #{path} of a counted one"
    end
    expect(seen).to be_empty

    call(:post, 'hide', user: create(:user, account: account, role: :administrator))
    expect(response).to have_http_status(:ok)
  end

  describe "Chatwoot's Delete" do
    before { comment }

    def delete_message(message)
      delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages/#{message.id}",
             headers: agent.create_new_auth_token, as: :json
      message.reload
    end

    let(:published) do
      stub_graph(:post, "#{comment.external_id}/comments", { id: '18000000000000900' })
      answer(written)
    end

    it 'deletes a published reply on the platform first' do
      succeeds(:delete, published.source_id)

      expect(delete_message(published)).to have_attributes(content: 'This message was deleted', content_attributes: { 'deleted' => true })
      expect(response).to have_http_status(:success)
      expect(seen.size).to eq(1)
      expect(Inclamo::Comment.known('facebook', '18000000000000900').state).to eq('deleted_by_store')
      expect(comment.reload).to have_attributes(state: 'visible', reply_external_id: nil)
      expect(actions.last).to have_attributes(kind: 'delete', outcome: 'done', user: agent)

      # And nothing publishes it again.
      expect(answer(published)).to have_attributes(content: 'This message was deleted')
    end

    it 'leaves the message with the reason when the platform refuses or does not answer' do
      stub_graph(:delete, published.source_id, graph_error(100, message: 'Not yours for specs'), status: 400)
      expect(delete_message(published).content).to eq('It is 49 pounds')
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to include('error' => 'platform_refused', 'reason' => 'Not yours for specs')

      stub_graph_silence(:delete, published.source_id)
      expect(delete_message(published).content).to eq('It is 49 pounds')
      expect(response).to have_http_status(:bad_gateway)
    end

    it "deletes a reply the store wrote in the platform's own app too" do
      own = create(:inclamo_comment, :own, thread: thread, external_id: '18000000000000700')
      message = written('Thank you!', sender: nil, **Inclamo::Comments::Mapping.comment_message_attributes(own))
      own.update!(message: message)
      succeeds(:delete, own.external_id)

      expect(delete_message(message).content).to eq('This message was deleted')
      expect(own.reload.state).to eq('deleted_by_store')
    end

    # Nothing is stubbed in these: a call to the platform would fail the example.
    it 'is only in the helpdesk for what the platform does not have' do
      automatic = answer(written('Hello', sender: nil))
      expect(delete_message(automatic).content).to eq('This message was deleted')
      expect(delete_message(comment.message).content).to eq('This message was deleted')
      expect(comment.reload).to have_attributes(state: 'visible', text: nil)
      # An edit does not bring the words back.
      edited = Inclamo::Comments::Remote::Comment.new(external_id: comment.external_id, text: 'My number is 07700 900124', hidden: false)
      Inclamo::Comments::Receiving::Follow.seen(comment, edited)
      expect(conversation.messages.incoming.pluck(:content)).to eq(['This message was deleted'])
      gone = create(:inclamo_comment, :own, thread: thread, state: 'deleted_by_author', message: written('Thanks', source_id: '18000000000000701'))
      expect(delete_message(gone.message).content).to eq('This message was deleted')

      waiting = written
      expect(delete_message(waiting).content).to eq('This message was deleted')
      expect(answer(waiting)).to have_attributes(status: 'sent', source_id: nil)
      expect(actions).to be_empty
    end

    describe 'of a reply without a known outcome' do
      let(:message) { written }
      let(:action) { Inclamo::CommentAction.begin!(comment: comment, kind: 'public_reply', user: agent, message: message, content: 'It is 49 pounds') }

      it 'waits while the reply is being published' do
        action

        expect(delete_message(message).content).to eq('It is 49 pounds')
        expect(response.parsed_body['error']).to eq('reply_in_progress')
      end

      it 'looks for the reply under the post, and deletes it there' do
        action.failed!(Inclamo::Comments::Error::Timeout.new)
        from = { id: store.external_id, name: 'Example Store' }
        stub_graph(:get, "#{comment.external_id}/comments",
                   { data: [facebook_comment(id: '18000000000000900', text: 'It is 49 pounds', from: from, created_time: Time.current.iso8601)] })
        succeeds(:delete, '18000000000000900')

        expect(delete_message(message).content).to eq('This message was deleted')
        expect(seen.size).to eq(1)
      end

      it 'waits while the platform may still be publishing it' do
        action.failed!(Inclamo::Comments::Error::Timeout.new)
        stub_graph(:get, "#{comment.external_id}/comments", { data: [] })

        expect(delete_message(message).content).to eq('It is 49 pounds')
        expect(response.parsed_body['error']).to eq('reply_in_progress')
      end

      it 'only blanks the message when the comment is gone with its replies' do
        action.failed!(Inclamo::Comments::Error::Timeout.new)
        comment.update!(state: 'deleted_by_author')
        travel(3.minutes)
        stub_graph(:get, "#{comment.external_id}/comments", graph_error(100, subcode: 33), status: 400)

        expect(delete_message(message).content).to eq('This message was deleted')
        expect(action.reload.outcome).to eq('refused')
      end

      it 'only blanks the message when the reply is not there, and keeps it when that cannot be told' do
        action.failed!(Inclamo::Comments::Error::Timeout.new)
        stub_graph(:get, "#{comment.external_id}/comments", graph_error(4), status: 400)
        expect(delete_message(message).content).to eq('It is 49 pounds')
        expect(response.parsed_body['error']).to eq('outcome_unknown')

        travel(3.minutes)
        stub_graph(:get, "#{comment.external_id}/comments", { data: [] })
        expect(delete_message(message).content).to eq('This message was deleted')
        expect(action.reload.outcome).to eq('refused')
      end
    end

    it "deletes the store's reply from the card as well, and blanks its message" do
      published
      own = Inclamo::Comment.known('facebook', '18000000000000900')
      succeeds(:delete, own.external_id)

      expect(call(:delete, id: own.id)['comment']).to include('state' => 'deleted_by_store')
      expect(published.reload).to have_attributes(content: 'This message was deleted', content_attributes: { 'deleted' => true })
    end
  end
end
