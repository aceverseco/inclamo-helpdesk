# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# The records of the Comments section and the keys that hold each thing once
# (capability social-comments).
RSpec.describe 'Comments records' do # rubocop:disable RSpec/DescribeClass
  include MetaCommentsStubs

  around { |example| with_comments_on { example.run } }

  # A second row with the same key, past the model's validation: what the
  # database says when two jobs overlap.
  def saved_twice(record, **changes)
    record.dup.tap { |copy| copy.assign_attributes(changes) }.save!(validate: false)
  end

  describe Inclamo::CommentAccount do
    let(:record) { create(:inclamo_comment_account, :with_inbox) }

    it 'is held once per platform and id in a store, and confirmed for one store of the installation' do
      expect(build(:inclamo_comment_account, account: record.account, external_id: record.external_id)).not_to be_valid
      expect(build(:inclamo_comment_account, external_id: record.external_id, confirmed_at: nil)).to be_valid

      [{ confirmed_at: nil }, { account_id: create(:account).id }].each do |changes|
        expect { described_class.transaction(requires_new: true) { saved_twice(record, inbox_id: nil, **changes) } }.to raise_error(ActiveRecord::RecordNotUnique)
      end
      expect(build(:inclamo_comment_account, :instagram, external_id: record.external_id)).to be_valid
    end

    it 'takes only the platforms there are' do
      expect(build(:inclamo_comment_account, platform: 'another')).not_to be_valid
    end

    it 'receives while its switch, its inbox and the installation allow it' do
      expect(record.receiving?).to be(true)
      expect(described_class.receiving('facebook')).to eq([record])
      expect(described_class.receiving('instagram')).to be_empty

      record.update!(enabled: false)
      expect([record.receiving?, described_class.receiving('facebook').exists?]).to eq([false, false])

      record.update!(enabled: true, stopped_reason: 'inbox_deleted')
      expect([record.receiving?, described_class.receiving('facebook').exists?]).to eq([false, false])
    end

    it 'receives nothing on a platform that is off, or for an account that is not on the list' do
      with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: nil) { expect([record.receiving?, described_class.receiving('facebook').exists?]).to eq([false, false]) }
      with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: '0') do
        expect([record.receiving?, described_class.receiving('facebook').exists?]).to eq([false, false])
      end
      with_comments_on(INCLAMO_META_COMMENT_ACCOUNTS: record.account_id.to_s) { expect(described_class.receiving('facebook')).to eq([record]) }
    end

    it 'says since when its comments are not read, after two failures in a row' do
      first = Time.zone.local(2026, 12, 20, 10)

      record.read_failed!('190', at: first)
      expect(record.unread_since).to be_nil
      record.read_failed!('190', at: first + 10.minutes)
      expect(record).to have_attributes(unread_since: first, read_error: '190', read_failures: 2)

      record.read_succeeded!
      expect(record).to have_attributes(unread_since: nil, read_error: nil, read_failures: 0)
    end

    it 'says since when the platform refuses the subscription' do
      checked = Time.zone.local(2026, 12, 20, 10)
      record.update!(subscription: 'refused', subscription_checked_at: checked)

      expect(record.unread_since).to eq(checked)
    end

    it 'counts the events that came while the platform was off' do
      described_class.count_dropped!('facebook', record.external_id, 3)
      described_class.count_dropped!('facebook', 'unknown')

      expect(record.reload).to have_attributes(dropped_events: 3, last_dropped_at: be_present)
    end
  end

  describe Inclamo::CommentMode do
    let(:account) { create(:account) }
    let(:page) { connect_page(account) }

    def starts(category)
      described_class.for(account.id, category).then { |mode| [mode.mode, mode.automatic_replies] }
    end

    def choose(network, **modes)
      set_up_comments(page, network: network).update!(modes: Inclamo::Meta::Comments.modes(modes.stringify_keys))
    end

    it 'starts as the default where nothing was set up' do
      expect(%w[product_question wants_to_buy spam].map { |category| starts(category) }).to eq([['draft', false], ['auto', false], ['auto', false]])
    end

    it 'starts as the setup of the comments says, of several the most careful one, until an administrator changes it' do
      choose('facebook', product_question: 'automatic', link_request: 'draft')
      expect([starts('product_question'), starts('wants_to_buy'), starts('praise')]).to eq([['auto', true], ['draft', false], ['auto', false]])

      choose('instagram', product_question: 'draft', link_request: 'draft')
      expect(starts('product_question')).to eq(['draft', false])

      create(:inclamo_comment_mode, account: account, category: 'wants_to_buy', mode: 'team_only')
      expect(described_class.all_for(account.id).to_h { |mode| [mode.category, mode.mode] })
        .to include('wants_to_buy' => 'team_only', 'product_question' => 'draft', 'spam' => 'auto')
    end
  end

  describe Inclamo::CommentPost do
    let(:record) { create(:inclamo_comment_post) }

    it 'is held once per account of comments' do
      expect(build(:inclamo_comment_post, comment_account: record.comment_account, external_id: record.external_id)).not_to be_valid
      expect { saved_twice(record) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it 'has the product or the link a person chose for the publication, whoever asks for one post or for many' do
      bound = bind_publication(record.account, record.external_id, source_id: record.comment_account.external_id, product_gid: 'gid://shopify/Product/1')
      other = create(:inclamo_comment_post, comment_account: record.comment_account)
      # The same publication in another store is another one's choice.
      bind_publication(create(:account), other.external_id, source_id: record.comment_account.external_id, url: 'https://example.com/lamp')

      expect(record).to have_attributes(bound: bound, product_id: 'gid://shopify/Product/1', decided?: true)
      expect(described_class.read_bound([described_class.find(record.id), other]).map(&:bound)).to eq([bound, nil])
      expect(other).to have_attributes(product_id: nil, decided?: false)

      bound.update!(product_gid: nil, url: 'https://example.com/lamp')
      expect(record.reload).to have_attributes(product_id: nil, decided?: true)
    end

    it 'has one on TikTok too' do
      video = create(:inclamo_comment_post, comment_account: create(:inclamo_comment_account, platform: 'tiktok'))
      bind_publication(video.account, video.external_id, network: 'tiktok', source_id: video.comment_account.external_id, product_gid: 'gid://shopify/Product/1')

      expect(video.product_id).to eq('gid://shopify/Product/1')
    end

    it 'is read by the polls for 30 days after its last activity' do
      record.update!(active_at: 31.days.ago)
      expect(described_class.active).to be_empty

      record.update!(active_at: 29.days.ago)
      expect(described_class.active).to eq([record])
    end
  end

  describe Inclamo::CommentThread do
    let(:record) { create(:inclamo_comment_thread) }

    it 'is held once per post and commenter' do
      expect { saved_twice(record, conversation_id: nil) }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "answers the commenter's last comment that is still there" do
      first = create(:inclamo_comment, thread: record, written_at: 3.hours.ago)
      last = create(:inclamo_comment, thread: record, written_at: 2.hours.ago)
      create(:inclamo_comment, :own, thread: record, written_at: 1.hour.ago)
      expect(record.last_comment).to eq(last)

      last.update!(state: 'deleted_by_author')
      expect(record.last_comment).to eq(first)
    end

    it 'follows a merge of contacts and goes with the contact' do
      comment = create(:inclamo_comment, thread: record)
      action = create(:inclamo_comment_action, comment: comment)
      kept = create(:contact, account: record.account)
      ContactMergeAction.new(account: record.account, base_contact: kept, mergee_contact: record.contact_inbox.contact).perform
      expect(record.reload.contact_inbox.contact).to eq(kept)

      record.contact_inbox.destroy!
      expect([described_class.exists?(record.id), Inclamo::CommentAction.exists?(action.id)]).to eq([false, false])
      # Its id stays, so that the platform telling of it again brings nobody back.
      expect(comment.reload).to have_attributes(thread_id: nil, text: nil, author_id: nil, author_name: nil)
      expect(Inclamo::CommentPost.exists?(record.post_id)).to be(true)
    end

    it 'keeps the ids and nothing of what was said once its conversation is deleted' do
      comment = create(:inclamo_comment, thread: record)
      action = create(:inclamo_comment_action, comment: comment, kind: 'public_reply', content: 'It is 49 pounds')

      record.conversation.destroy!

      expect(record.reload.conversation_id).to be_nil
      expect(comment.reload).to have_attributes(text: nil, author_name: nil, external_id: be_present)
      expect(action.reload.content).to be_nil
    end
  end

  describe Inclamo::Comment do
    let(:record) { create(:inclamo_comment) }

    it 'is held once per platform and id' do
      expect(build(:inclamo_comment, thread: record.thread, external_id: record.external_id)).not_to be_valid
      expect { saved_twice(record) }.to raise_error(ActiveRecord::RecordNotUnique)
      expect(described_class.known('facebook', record.external_id)).to eq(record)
      expect(described_class.known('instagram', record.external_id)).to be_nil
    end

    it 'keeps neither text nor author when it is only counted' do
      counted = create(:inclamo_comment, :counted_only)

      expect(counted).to have_attributes(counted_only?: true, text: nil)
      expect(build(:inclamo_comment, :counted_only, post: counted.post, text: 'Hello')).not_to be_valid
      expect(described_class.received).to eq([record])
    end

    it 'opens a conversation only when it is new' do
      start = Time.zone.local(2026, 12, 20)
      fresh = ->(written, read) { described_class.fresh?(written_at: written, first_read_at: read, started_at: start) }

      expect(fresh.call(start + 1.hour, start + 2.hours)).to be(true)
      expect(fresh.call(start - 1.minute, start)).to be(false)
      expect(fresh.call(start + 1.hour, start + 26.hours)).to be(false)
      expect(fresh.call(nil, start)).to be(false)
    end

    it 'counts as deleted after two complete readings in a row without it' do
      expect(record.missed_reading!).to be(false)
      record.seen_in_reading!
      expect(record.missed_reading!).to be(false)
      expect(record.missed_reading!).to be(true)
    end

    it 'loses its text when its author deletes it' do
      record.deleted_by_author!

      expect(record.reload).to have_attributes(text: nil, state: 'deleted_by_author', deleted_on_platform?: true)
    end
  end

  describe Inclamo::CommentAction do
    let(:comment) { create(:inclamo_comment) }
    let(:user) { create(:user, account: comment.account) }
    let(:timeout) { Inclamo::Comments::Error::Timeout.new }
    let(:refusal) { Inclamo::Comments::Error::Refused.new(code: 100, reason: 'Not allowed for specs') }

    it 'is written before the call and leaves its effect on the comment once done' do
      { 'hide' => { state: 'hidden' }, 'show' => { state: 'visible' }, 'like' => { liked: true }, 'unlike' => { liked: false },
        'delete' => { state: 'deleted_by_store', text: 'How much is the lamp?' } }.each do |kind, effect|
        action = described_class.begin!(comment: comment, kind: kind, user: user)
        expect(action).to have_attributes(outcome: 'pending', user: user, account_id: comment.account_id)

        action.done!
        expect(comment.reload).to have_attributes(effect), kind
        expect(action.reload).to have_attributes(outcome: 'done', settled_at: be_present)
      end
    end

    it 'keeps the reason of a refusal and changes nothing on the comment' do
      action = described_class.begin!(comment: comment, kind: 'hide', user: user).failed!(refusal)

      expect(action).to have_attributes(outcome: 'refused', error_code: '100', error_reason: 'Not allowed for specs')
      expect(comment.reload.state).to eq('visible')
      expect(described_class.begin!(comment: comment, kind: 'hide').failed!(timeout)).to have_attributes(outcome: 'unknown', error_code: 'timeout')
    end

    describe 'a private message' do
      it 'is sent once per comment, and may be tried again only after a refusal' do
        first = described_class.begin!(comment: comment, kind: 'private_message', content: 'Hello')
        expect(comment.reload.private_message_state).to eq('sending')
        expect { described_class.begin!(comment: comment, kind: 'private_message') }.to raise_error(Inclamo::Comments::NotAllowed, 'private_message_sent')

        first.failed!(refusal)
        expect(comment.reload.private_message_state).to eq('refused')

        second = described_class.begin!(comment: comment, kind: 'private_message', content: 'Hello')
        second.failed!(timeout)
        expect(comment.reload.private_message_state).to eq('unknown')
        expect { described_class.begin!(comment: comment, kind: 'private_message') }.to raise_error(Inclamo::Comments::NotAllowed)
        expect { described_class.transaction(requires_new: true) { first.update!(outcome: 'done') } }.to raise_error(ActiveRecord::RecordNotUnique)
      end

      it 'names its message in the direct inbox once sent' do
        message = create(:message, account: comment.account)
        described_class.begin!(comment: comment, kind: 'private_message').done!(external_id: 'm_1', message: message)

        expect(comment.reload).to have_attributes(private_message_state: 'sent', direct_message: message)
      end
    end

    describe 'a public reply' do
      let(:message) { create(:message, account: comment.account, conversation: comment.thread.conversation, message_type: :outgoing, content: 'It is 49 pounds') }

      def reply!(on: comment, text: 'It is 49 pounds', message: nil)
        described_class.begin!(comment: on, kind: 'public_reply', user: user, message: message, content: text)
      end

      it 'keeps one row per message, however often it is tried' do
        first = reply!(message: message)
        first.failed!(refusal)
        second = reply!(message: message)

        expect(second).to eq(first)
        expect(second).to have_attributes(outcome: 'pending', error_code: nil)
        second.done!(external_id: '10_30')
        expect(comment.reload.reply_external_id).to eq('10_30')
        expect(described_class.public_reply_of(message)).to eq(first)
      end

      it 'is found again under the post when the answer to it was lost' do
        action = reply!
        action.failed!(timeout)
        claim = lambda do |parent, text|
          described_class.claim_published!(post: comment.post, external_id: '10_30', parent_external_id: parent, text: text)
        end

        expect(claim.call(comment.external_id, 'Something else')).to be_nil
        expect(claim.call('another', 'It is 49 pounds')).to be_nil
        expect(claim.call(comment.external_id, "It is  49 pounds\n")).to eq(action)
        expect(action.reload).to have_attributes(outcome: 'done', external_id: '10_30')
        # The same reply read again.
        expect(claim.call(comment.external_id, nil)).to eq(action)
      end

      it 'is found under the first-level comment when it answered a reply' do
        nested = create(:inclamo_comment, thread: comment.thread, parent_external_id: comment.external_id)
        action = reply!(on: nested)

        expect(described_class.claim_published!(post: comment.post, external_id: '10_31', parent_external_id: comment.external_id, text: 'It is 49 pounds')).to eq(action)
      end

      it 'is not taken for one of another post' do
        reply!
        other = create(:inclamo_comment_post, comment_account: comment.post.comment_account)

        expect(described_class.claim_published!(post: other, external_id: '10_32', parent_external_id: comment.external_id, text: 'It is 49 pounds')).to be_nil
      end
    end
  end
end
