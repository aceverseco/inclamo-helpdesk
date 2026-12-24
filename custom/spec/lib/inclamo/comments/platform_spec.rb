# frozen_string_literal: true

require 'rails_helper'

# What each platform can do with a comment and its limits.
RSpec.describe Inclamo::Comments::Platform do
  let(:facebook) { described_class.for('facebook') }
  let(:instagram) { described_class.for('instagram') }
  let(:thread) { Inclamo::CommentThread.new }

  def comment(**attributes)
    Inclamo::Comment.new({ thread: thread, external_id: '10_20', written_at: 1.hour.ago, state: 'visible' }.merge(attributes))
  end

  def open_actions(comment)
    described_class::ACTIONS.select { |action| facebook.refusal(action, comment).nil? }
  end

  it 'knows the two platforms and their channels, and no other' do
    expect([facebook, instagram].map { |rules| [rules.name, rules.channel] }).to eq([%w[facebook facebook_comment], %w[instagram instagram_comment]])
    expect { described_class.for('another') }.to raise_error(ArgumentError)
  end

  it 'offers what the comment is open for' do
    expect(open_actions(comment)).to eq(%i[public_reply private_message hide like delete])
    expect(open_actions(comment(state: 'hidden', liked: true))).to eq(%i[public_reply private_message show unlike delete])
    expect(open_actions(comment(state: 'deleted_by_author'))).to eq([])
    expect(open_actions(comment(own: true))).to eq(%i[delete])
  end

  it 'names the reason of what is not open' do
    expect(facebook.refusal(:hide, comment(state: 'deleted_by_store'))).to eq(:comment_deleted)
    expect(facebook.refusal(:like, comment(own: true))).to eq(:own_comment)
    expect(facebook.refusal(:hide, comment(state: 'hidden'))).to eq(:already_hidden)
    expect(facebook.refusal(:show, comment)).to eq(:not_hidden)
    expect(facebook.refusal(:like, comment(liked: true))).to eq(:already_liked)
    expect(facebook.refusal(:unlike, comment)).to eq(:not_liked)
    expect(facebook.refusal(:pin, comment)).to eq(:unsupported)
  end

  it 'takes one private message per comment, within 7 days' do
    expect(facebook.refusal(:private_message, comment(written_at: 7.days.ago + 1.minute))).to be_nil
    expect(facebook.refusal(:private_message, comment(written_at: 8.days.ago))).to eq(:private_message_too_late)
    expect(facebook.refusal(:private_message, comment(written_at: nil))).to eq(:private_message_too_late)
    expect(%w[sending sent unknown].map { |state| instagram.refusal(:private_message, comment(private_message_state: state)) }.uniq).to eq([:private_message_sent])
    expect(instagram.refusal(:private_message, comment(private_message_state: 'refused'))).to be_nil
  end

  it 'answers on Instagram under a first-level comment that is not hidden' do
    reply = comment(parent_external_id: '10_1')

    expect([instagram.reply_target(reply), facebook.reply_target(reply)]).to eq(%w[10_1 10_20])
    expect(instagram.reply_target(comment)).to eq('10_20')
    expect(instagram.refusal(:public_reply, comment(state: 'hidden'))).to eq(:comment_hidden)
    expect(facebook.refusal(:public_reply, comment(state: 'hidden'))).to be_nil
  end

  it "has no likes on Instagram while the sign-in does not ask for Instagram's permission" do
    actions = %i[like unlike].map { |action| [instagram.offers?(action), instagram.refusal(action, comment)] }
    expect(actions).to eq([[false, :unsupported]] * 2)

    stub_const('Inclamo::Meta::Comments::PERMISSIONS', ['instagram_manage_engagement'])
    expect(instagram.refusal(:like, comment)).to be_nil
  end

  it 'measures a private message in characters on Facebook and in bytes on Instagram' do
    expect(facebook.private_text_refusal('é' * 2_000)).to be_nil
    expect(facebook.private_text_refusal('é' * 2_001)).to eq(:text_too_long)
    expect(instagram.private_text_refusal('é' * 500)).to be_nil
    expect(instagram.private_text_refusal('é' * 501)).to eq(:text_too_long)
    expect(instagram.private_text_refusal(' ')).to eq(:text_missing)
  end

  it 'reads Instagram more often until Meta sends its events' do
    with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: '7') { expect([facebook.poll_every, instagram.poll_every]).to eq([10.minutes, 5.minutes]) }
    with_modified_env(INCLAMO_META_COMMENT_ACCOUNTS: '*') { expect(instagram.poll_every).to eq(10.minutes) }
  end
end
