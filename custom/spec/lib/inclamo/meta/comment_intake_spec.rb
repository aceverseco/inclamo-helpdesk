# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

# Who said what to whom, however the comments arrived.
RSpec.describe Inclamo::Meta::CommentIntake do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:page) { set_up_comments(inbox) }
  let(:instagram) { set_up_comments(inbox, network: 'instagram') }
  let(:at) { MetaCommentStubs::WRITTEN_AT }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  alias_method :comment, :remote_comment

  def kinds(setup)
    setup.comments.order(:external_id).pluck(:external_id, :kind).to_h
  end

  def waiting(setup)
    setup.comments.waiting.order(:external_id).pluck(:external_id)
  end

  def thread_of(setup, id)
    stored_comment(setup, id).thread
  end

  def store(id, **)
    comment(id, by: MetaCommentStubs::STORE, **)
  end

  def instagram_store(id, **)
    comment(id, by: MetaCommentStubs::INSTAGRAM_STORE, **)
  end

  describe 'a comment of a shopper' do
    it 'is kept with its publication and its thread, and waits for a reply' do
      take_comments(page, comment('1001_1', attachment_type: 'photo', permalink: 'https://www.facebook.com/example/posts/1?comment_id=1'))

      expect(page.posts.sole).to have_attributes(
        publication_id: '100000000000001_1001', kind: 'post', caption: 'Winter boots are back', permalink: 'https://www.facebook.com/example/posts/1',
        preview_url: 'https://scontent.example.com/boots.jpg', published_at: Time.utc(2026, 11, 20, 10)
      )
      expect(page.threads.sole).to have_attributes(account: account, post: page.posts.sole, author_key: '5001', author_name: 'Alice',
                                                   last_comment_at: at)
      expect(page.comments.sole).to have_attributes(
        thread: page.threads.sole, external_id: '1001_1', parent_external_id: nil, kind: 'question', state: 'visible', text: 'How much?',
        attachment_type: 'photo', permalink: 'https://www.facebook.com/example/posts/1?comment_id=1', written_at: at, answered_at: nil
      )
    end

    it 'is one comment however often it comes' do
      3.times { take_comments(page, comment('1001_1')) }

      expect([page.posts, page.threads, page.comments].map(&:count)).to eq([1, 1, 1])
    end

    it 'is taken in however late it is read, and not when it was written before the setup began' do
      activated_at = page.activated_at
      take_comments(page, comment('1001_1', at: activated_at - 1.second), comment('1001_2', at: activated_at),
                    comment('1001_3', at: 200.days.ago - 2.years))
      travel_to(40.days.from_now) { take_comments(page, comment('1001_4', at: at)) }

      expect(kinds(page).keys).to eq(%w[1001_2 1001_4])
      take_comments(page, comment('1002_1', at: activated_at - 1.day), publication: comment_publication(page, '1002'))
      expect(page.posts.count).to eq(1)
    end

    it 'follows an edit and a hiding, and never comes back once deleted' do
      take_comments(page, comment('1001_1'))
      take_comments(page, comment('1001_1', text: 'How much are they?', hidden: true))
      expect(stored_comment(page, '1001_1')).to have_attributes(text: 'How much are they?', state: 'hidden')
      expect(waiting(page)).to eq([])

      take_comments(page, comment('1001_1', text: nil, attachment_type: 'photo', hidden: nil))
      expect(stored_comment(page, '1001_1')).to have_attributes(text: nil, attachment_type: 'photo', state: 'hidden')

      described_class.new(page).remove('1001_1', at: Time.current)
      take_comments(page, comment('1001_1'))
      expect(stored_comment(page, '1001_1')).to have_attributes(state: 'deleted', text: nil, attachment_type: nil, permalink: nil)
    end

    it 'keeps what the helpdesk changed after the reading began' do
      intake = described_class.new(page, as_of: 1.minute.ago)
      take_comments(page, comment('1001_1'))
      stored_comment(page, '1001_1').update!(state: 'hidden')

      intake.take(comment_publication(page), [comment('1001_1', text: 'Old words')])

      expect(stored_comment(page, '1001_1')).to have_attributes(state: 'hidden', text: 'How much?')
    end

    it 'shows the publication as Meta showed it last' do
      take_comments(page, comment('1001_1'))
      take_comments(page, comment('1001_1'), publication: comment_publication(page, caption: 'Boots, restocked', type: 'reel'))

      expect(page.posts.sole).to have_attributes(caption: 'Boots, restocked', kind: 'reel')
      described_class.new(page).take(page.posts.sole, [comment('1001_1', text: 'Still there?')])
      expect(page.posts.sole.caption).to eq('Boots, restocked')
      expect(stored_comment(page, '1001_1').text).to eq('Still there?')
    end
  end

  describe 'threads' do
    it 'are of one person under one publication: a name alone puts nobody together' do
      namesake = %w[5009 Alice]
      take_comments(page, comment('1001_1'), comment('1001_2', at: at + 1.minute), comment('1001_3', at: at + 2.minutes),
                    comment('1001_4', by: namesake))
      take_comments(page, comment('1002_1'), publication: comment_publication(page, '1002'))

      expect(page.threads.map { |thread| [thread.author_key, thread.post.publication_id.split('_').last, thread.comments.count] })
        .to contain_exactly(['5001', '1001', 3], ['5009', '1001', 1], ['5001', '1002', 1])
      expect(thread_of(page, '1001_3').last_comment_at).to eq(at + 2.minutes)
    end

    it 'keep a comment without an author apart, and give it to the author when Meta names them' do
      take_comments(page, comment('1001_1', by: nil), comment('1001_2', by: nil), store('1001_3', at: at + 1.minute, parent_id: '1001_1'))
      take_comments(page, comment('1001_9', at: at - 1.minute))

      expect(page.threads.pluck(:author_key, :author_name)).to contain_exactly(['comment:1001_1', nil], ['comment:1001_2', nil], %w[5001 Alice])
      expect(waiting(page)).to eq(%w[1001_2 1001_9])

      take_comments(page, comment('1001_1'))
      expect(page.threads.pluck(:author_key)).to contain_exactly('comment:1001_2', '5001')
      alices = page.threads.find_by(author_key: '5001')
      expect(alices.comments.pluck(:external_id)).to match_array(%w[1001_9 1001_1 1001_3])
      expect(alices.last_comment_at).to eq(at + 1.minute)

      take_comments(page, comment('1001_1', by: nil))
      expect(thread_of(page, '1001_1')).to eq(alices)
    end

    it 'keep a name Meta gives without an id, which puts nobody together' do
      take_comments(instagram, comment('1', by: [nil, 'alice.a']), comment('2', by: [nil, 'alice.a']))

      expect(instagram.threads.order(:author_key).pluck(:author_key, :author_name)).to eq([%w[comment:1 alice.a], %w[comment:2 alice.a]])
    end

    it 'take the new name of a person' do
      take_comments(page, comment('1001_1', by: ['5001', nil]))
      take_comments(page, comment('1001_1', by: %w[5001 Alicia]))
      take_comments(page, comment('1001_1', by: ['5001', nil]))

      expect(page.threads.sole.author_name).to eq('Alicia')
    end

    it "are the accounts' own where two set up one Page" do
      other = set_up_comments(create_page_inbox(create(:account)))
      take_comments(page, comment('1001_1'))
      take_comments(other, comment('1001_1'))
      described_class.new(page).remove('1001_1', at: Time.current)

      expect(stored_comment(page, '1001_1')).to be_deleted
      expect(stored_comment(other, '1001_1')).to have_attributes(state: 'visible', text: 'How much?')
      expect(other.threads.sole.account).to eq(other.account)
    end
  end

  describe 'a deletion' do
    it 'that is known before the comment leaves a mark, and the comment stays away' do
      described_class.new(page).remove('1001_1', at: at)
      described_class.new(page).remove('1001_1', at: at)
      take_comments(page, comment('1001_1'), comment('1001_2', by: MetaCommentStubs::BOB, parent_id: '1001_1'))

      expect(stored_comment(page, '1001_1')).to have_attributes(state: 'deleted', thread: nil, text: nil, kind: 'unplaced')
      expect(page.comments.count).to eq(2)
    end

    it 'from before the setup began leaves nothing' do
      described_class.new(page).remove('1001_1', at: page.activated_at - 1.second)

      expect(page.comments.count).to eq(0)
    end

    it 'takes the name of a shopper along with the last of their comments, and keeps their id' do
      take_comments(page, comment('1001_1'), comment('1001_2', at: at + 1.minute), store('1001_3', at: at + 2.minutes, parent_id: '1001_1'))
      described_class.new(page).remove('1001_1', at: Time.current)
      expect(page.threads.sole.author_name).to eq('Alice')

      described_class.new(page).remove('1001_2', at: Time.current)
      take_comments(page, comment('1001_1'), comment('1001_2', at: at + 1.minute))
      expect(page.threads.sole).to have_attributes(author_key: '5001', author_name: nil)

      take_comments(page, comment('1001_4', at: at + 3.minutes))
      expect(page.threads.sole.author_name).to eq('Alice')
    end

    it 'takes the names of those along who only replied under it on Instagram' do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, at: at + 1.minute, parent_id: '1'))
      described_class.new(instagram).remove('1', at: Time.current)

      expect(instagram.threads.pluck(:author_name)).to eq([nil, nil])
    end

    it 'takes the replies along on Instagram' do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE), instagram_store('2', parent_id: '1', at: at + 1.minute),
                    comment('3', by: MetaCommentStubs::INSTAGRAM_BOB))
      described_class.new(instagram).remove('1', at: Time.current)

      expect(instagram.comments.order(:external_id).pluck(:state)).to eq(%w[deleted deleted visible])
    end
  end

  describe 'whom a reply speaks to on Facebook' do
    let(:bob) { MetaCommentStubs::BOB }

    it 'is the store under its comment, and another shopper under theirs' do
      take_comments(
        page, comment('1001_1'), store('1001_2', at: at + 1.minute, parent_id: '1001_1'),
        comment('1001_3', at: at + 2.minutes, parent_id: '1001_2', parent_author_id: MetaStubs::PAGE_ID),
        comment('1001_4', by: bob, at: at + 3.minutes, parent_id: '1001_1', parent_author_id: '5001'),
        comment('1001_5', by: bob, at: at + 4.minutes, parent_id: '1001_1', parent_author_id: '5001', named: [MetaStubs::PAGE_ID]),
        comment('1001_6', by: bob, at: at + 5.minutes, parent_id: '1001_9', parent_author_id: '5001')
      )

      expect(kinds(page)).to eq('1001_1' => 'question', '1001_2' => 'store', '1001_3' => 'question', '1001_4' => 'aside',
                                '1001_5' => 'question', '1001_6' => 'aside')
      expect(waiting(page)).to eq(%w[1001_3 1001_5])
    end

    it "is the store under the shopper's own comment once it has answered there, and not before" do
      take_comments(
        page, comment('1001_1'), comment('1001_2', at: at + 1.minute, parent_id: '1001_1', parent_author_id: '5001'),
        store('1001_3', at: at + 2.minutes, parent_id: '1001_1'),
        comment('1001_4', at: at + 3.minutes, parent_id: '1001_1', parent_author_id: '5001'),
        comment('1001_5', at: at + 4.minutes, parent_id: '1001_1', parent_author_id: '5001', named: ['5002'])
      )

      expect(kinds(page)).to eq('1001_1' => 'question', '1001_2' => 'aside', '1001_3' => 'store', '1001_4' => 'question', '1001_5' => 'aside')
      2.times { take_comments(page, comment('1001_2', at: at + 1.minute, parent_id: '1001_1', parent_author_id: '5001')) }
      expect(kinds(page)['1001_2']).to eq('aside')
    end

    it "is known from the store's answer in the same reading, written before the setup began" do
      old = page.activated_at - 1.day
      reply = comment('1001_3', parent_id: '1001_1', parent_author_id: '5001')
      take_comments(page, reply)
      expect(kinds(page)).to eq('1001_3' => 'aside')

      take_comments(page, comment('1001_1', at: old), store('1001_2', at: old + 1.hour, parent_id: '1001_1'), reply)
      expect(kinds(page)).to eq('1001_3' => 'question')

      take_comments(page, reply)
      expect(kinds(page)).to eq('1001_3' => 'question')
    end

    it 'is not known while the comment it answers is not, and is decided when it comes' do
      take_comments(page, comment('1001_2', by: bob, at: at + 1.minute, parent_id: '1001_1'),
                    comment('1001_4', by: bob, at: at + 1.minute, parent_id: '1001_3'))
      expect(kinds(page)).to eq('1001_2' => 'unplaced', '1001_4' => 'unplaced')
      expect(waiting(page)).to eq([])

      take_comments(page, comment('1001_1'))
      expect(kinds(page)).to include('1001_2' => 'aside', '1001_4' => 'unplaced')

      # The store's own word that nobody was answered with is not kept, and is known all the same.
      take_comments(page, store('1001_3'))
      expect(kinds(page)).to eq('1001_1' => 'question', '1001_2' => 'aside', '1001_4' => 'question')
    end

    it 'is taken for the store after its answer where Meta names nobody' do
      take_comments(page, comment('1001_1', by: nil), comment('1001_2', by: nil, at: at + 1.minute, parent_id: '1001_1'),
                    store('1001_3', at: at + 2.minutes, parent_id: '1001_1'),
                    comment('1001_4', by: nil, at: at + 3.minutes, parent_id: '1001_1'))

      expect(kinds(page)).to eq('1001_1' => 'question', '1001_2' => 'aside', '1001_3' => 'store', '1001_4' => 'question')
    end
  end

  describe 'whom a reply speaks to on Instagram, where all stand under the first comment' do
    let(:alice) { MetaCommentStubs::INSTAGRAM_ALICE }
    let(:bob) { MetaCommentStubs::INSTAGRAM_BOB }

    it 'is whoever it names, else whoever wrote the first' do
      under = { parent_id: '1', parent_author_id: alice.first }
      take_comments(
        instagram, comment('1', by: alice), comment('2', by: bob, at: at + 1.minute, named: ['alice.a'], **under),
        comment('3', by: bob, at: at + 2.minutes, named: ['example.boots'], **under), comment('4', by: bob, at: at + 3.minutes, **under),
        comment('5', by: alice, at: at + 4.minutes, **under), instagram_store('6', at: at + 5.minutes, **under),
        comment('7', by: alice, at: at + 6.minutes, **under), comment('8', by: alice, at: at + 7.minutes, named: ['bob_b'], **under),
        comment('9', by: bob, at: at + 8.minutes, parent_id: '0', parent_author_id: MetaStubs::INSTAGRAM_ID)
      )

      expect(kinds(instagram)).to eq('1' => 'question', '2' => 'aside', '3' => 'question', '4' => 'aside', '5' => 'aside', '6' => 'store',
                                     '7' => 'question', '8' => 'aside', '9' => 'question')
    end
  end

  describe 'the name of an Instagram account' do
    it 'is kept with the first comment, and again when Meta gives another one' do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE))
      expect(instagram.reload.username).to eq('example.boots')

      take_comments(instagram, comment('2', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    publication: comment_publication(instagram, account_name: 'example.shoes'))
      expect(instagram.reload.username).to eq('example.shoes')
    end

    it 'is not the name of its Page, by which a publication goes that Meta names nobody for' do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    publication: comment_publication(instagram, account_name: inbox.name))
      take_comments(page, comment('1001_1'), publication: comment_publication(page, account_name: 'Another Page'))

      expect([instagram, page].map { |setup| setup.reload.username }).to eq([nil, nil])
    end
  end

  describe "the store's own comment" do
    it 'from another application answers what the person asked before it, and nothing later' do
      take_comments(page, comment('1001_1'), comment('1001_2', at: at + 1.minute), comment('1001_9', by: MetaCommentStubs::BOB),
                    store('1001_3', at: at + 2.minutes, parent_id: '1001_1', text: 'They are 80 euros'), comment('1001_4', at: at + 3.minutes))

      expect(stored_comment(page, '1001_3')).to have_attributes(kind: 'store', thread: thread_of(page, '1001_1'), text: 'They are 80 euros',
                                                                answered_at: nil)
      expect(page.comments.where.not(answered_at: nil).pluck(:external_id, :answered_at))
        .to contain_exactly(['1001_1', at + 2.minutes], ['1001_2', at + 2.minutes])
      expect(waiting(page)).to eq(%w[1001_4 1001_9])
      expect(thread_of(page, '1001_1').last_comment_at).to eq(at + 3.minutes)
    end

    it 'answers also a question that is read later than itself' do
      take_comments(page, comment('1001_1'), store('1001_3', at: at + 2.minutes, parent_id: '1001_1'))
      take_comments(page, comment('1001_2', at: at + 1.minute))

      expect(stored_comment(page, '1001_2').answered_at).to eq(at + 2.minutes)
      expect(waiting(page)).to eq([])
    end

    it 'goes to the person it names on Instagram, wherever it stands' do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    comment('2', by: %w[6002 Bob_B], at: at + 1.minute, parent_id: '1', named: ['example.boots']),
                    instagram_store('3', at: at + 2.minutes, parent_id: '1', named: ['bob_b']))

      expect(thread_of(instagram, '3')).to eq(thread_of(instagram, '2'))
      expect(waiting(instagram)).to eq(['1'])

      take_comments(instagram, instagram_store('4', at: at + 3.minutes, parent_id: '1', named: ['somebody.else']))
      expect(thread_of(instagram, '4')).to eq(thread_of(instagram, '1'))
      expect(waiting(instagram)).to eq([])
    end

    it 'goes to the one under whose comment it stands where several go by the name, as while Meta gives no ids' do
      nameless = [nil, 'alice.a']
      take_comments(instagram, comment('1', by: nameless), comment('2', by: nameless, at: at + 1.minute, text: 'Do you ship to Kyiv?'),
                    instagram_store('3', at: at + 2.minutes, parent_id: '1', named: ['alice.a']))
      expect(waiting(instagram)).to eq(['2'])
      expect(thread_of(instagram, '3')).to eq(thread_of(instagram, '1'))

      take_comments(instagram, comment('4', by: nameless, at: at + 3.minutes, parent_id: '1', named: ['example.boots']),
                    instagram_store('5', at: at + 4.minutes, parent_id: '1', named: ['alice.a']))
      expect(thread_of(instagram, '5')).to eq(thread_of(instagram, '4'))
      expect(waiting(instagram)).to eq(['2'])
    end

    it 'is not kept where no known shopper is answered' do
      take_comments(page, store('1001_1'), store('1001_2', parent_id: '1001_1'), store('1001_3', parent_id: '1001_99'), comment('1001_4'))

      expect(kinds(page)).to eq('1001_4' => 'question')
    end

    it 'follows its own edits and deletion, while the question stays answered' do
      take_comments(page, comment('1001_1'), store('1001_2', at: at + 1.minute, parent_id: '1001_1', text: '80 euros'))
      take_comments(page, store('1001_2', at: at + 1.minute, parent_id: '1001_1', text: '90 euros'))
      expect(stored_comment(page, '1001_2').text).to eq('90 euros')

      described_class.new(page).remove('1001_2', at: Time.current)
      take_comments(page, comment('1001_1'), store('1001_2', at: at + 1.minute, parent_id: '1001_1', text: '90 euros'))
      expect(stored_comment(page, '1001_2')).to have_attributes(state: 'deleted', text: nil)
      expect(waiting(page)).to eq([])
    end
  end

  describe 'a reply of the helpdesk itself' do
    let(:sent_at) { at + 10.minutes }
    let(:bobs) { stored_comment(instagram, '2') }

    before do
      take_comments(instagram, comment('1', by: MetaCommentStubs::INSTAGRAM_ALICE),
                    comment('2', by: MetaCommentStubs::INSTAGRAM_BOB, at: at + 1.minute, parent_id: '1', named: ['example.boots']))
    end

    def reply(**facts)
      travel_to(sent_at) do
        bobs.actions.create!(operation_id: SecureRandom.uuid, kind: 'reply', text: 'Yes, we do', **facts)
      end
    end

    it 'belongs to the comment it was written to' do
      reply(state: 'done', external_id: '3')
      take_comments(instagram, instagram_store('3', at: sent_at, parent_id: '1', text: 'Yes, we do'))

      expect(thread_of(instagram, '3')).to eq(bobs.thread)
      expect(waiting(instagram)).to eq(['1'])
    end

    it 'that Meta never answered about is found by its text under the same comment, and only there' do
      unknown = reply(state: 'unknown')
      earlier = instagram_store('3', at: sent_at - 1.minute, parent_id: '1', text: 'Yes, we do')
      take_comments(instagram, earlier, instagram_store('4', at: sent_at + 1.second, parent_id: '1', text: 'Yes'),
                    instagram_store('5', at: sent_at + 1.second, parent_id: '0', text: 'Yes, we do'))
      expect(unknown.reload).to have_attributes(state: 'unknown', external_id: nil)

      take_comments(instagram, instagram_store('6', at: sent_at + 2.seconds, parent_id: '1', text: "Yes,  we do\n"))
      expect(unknown.reload).to have_attributes(state: 'done', external_id: '6', problem: nil)
      expect(thread_of(instagram, '6')).to eq(bobs.thread)
      expect(bobs.reload.answered_at).to eq(sent_at + 2.seconds)

      take_comments(instagram, instagram_store('7', at: sent_at + 3.seconds, parent_id: '1', text: 'Yes, we do'))
      expect(unknown.reload.external_id).to eq('6')
    end

    it 'goes along when Meta names the author of the comment in the reading that shows it' do
      take_comments(page, comment('1001_1', by: nil))
      unknown = stored_comment(page, '1001_1').actions.create!(operation_id: 'one', kind: 'reply', text: 'Yes', state: 'unknown', created_at: sent_at)

      take_comments(page, comment('1001_1'), store('1001_2', at: sent_at + 1.second, parent_id: '1001_1', text: 'Yes'))

      expect(unknown.reload).to have_attributes(state: 'done', external_id: '1001_2')
      expect(page.threads.sole).to have_attributes(author_key: '5001', author_name: 'Alice')
      expect(thread_of(page, '1001_2')).to eq(page.threads.sole)
      expect(waiting(page)).to eq([])
    end

    it 'is left to whoever is sending it at this moment, and settled when that broke off' do
      sending = reply(state: 'sending')
      own = instagram_store('3', at: sent_at + 1.second, parent_id: '1', text: 'Yes, we do')

      travel_to(sent_at + 5.seconds) { take_comments(instagram, own) }
      expect(sending.reload).to have_attributes(state: 'sending', external_id: nil)
      expect(thread_of(instagram, '3')).to eq(bobs.thread)

      travel_to(sent_at + 5.minutes) { take_comments(instagram, own) }
      expect(sending.reload).to have_attributes(state: 'done', external_id: '3')
    end
  end

  it "makes nothing of Chatwoot's" do
    counted = [Conversation, Message, Contact, ContactInbox, Inclamo::SlaTimer]
    page

    come_and_go = lambda do
      take_comments(page, comment('1001_1'), store('1001_2', at: at + 1.minute, parent_id: '1001_1'), comment('1001_3', by: nil))
      described_class.new(page).remove('1001_1', at: Time.current)
    end

    expect { expect(&come_and_go).not_to have_enqueued_job }.not_to(change { counted.map(&:count) })
  end

  # A notice, its repetition and a refresh, each with a database connection of
  # its own, so this runs outside the examples' transaction and removes what it
  # made.
  describe 'at the same moment' do
    self.use_transactional_tests = false

    after do
      Inclamo::MetaCommentSource.where(id: page.id).delete_all
      Inbox.where(id: inbox.id).delete_all
      Channel::FacebookPage.where(id: inbox.channel_id).delete_all
      Account.where(id: account.id).delete_all
    end

    def together(works)
      ready = Queue.new
      threads = works.map do |work|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ready.pop
            work.call(described_class.new(Inclamo::MetaCommentSource.find(page.id)))
          end
        end
      end
      works.size.times { ready << :go }
      threads.each(&:value)
    end

    it 'keeps one of each, and a deletion among them for good' do
      # Whoever comes first is held between looking and writing.
      publication = comment_publication(page)
      publication.define_singleton_method(:caption) { sleep(0.2) && 'Winter boots are back' }
      taking = ->(intake) { intake.take(publication, [comment('1001_1'), comment('1001_2')]) }
      removing = ->(intake) { intake.remove('1001_2', at: Time.current) }

      together([taking, taking, removing, taking])

      expect([page.posts, page.threads].map(&:count)).to eq([1, 1])
      expect(page.comments.order(:external_id).pluck(:external_id, :state)).to eq([%w[1001_1 visible], %w[1001_2 deleted]])
    end
  end
end
