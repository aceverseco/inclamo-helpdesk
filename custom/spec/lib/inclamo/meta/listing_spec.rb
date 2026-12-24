# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')

RSpec.describe Inclamo::Meta::Listing do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:page) { Inclamo::Meta::Source.of(inbox).first }
  let(:instagram) { Inclamo::Meta::Source.of(inbox).last }

  def listed(source, kind, fixture)
    described_class.new(source, kind).publications(meta_fixture(fixture)['data'])
  end

  it "asks for a Page's posts and Reels, and an Instagram account's media" do
    expect(described_class.of(page).map(&:path)).to eq(["#{MetaStubs::PAGE_ID}/published_posts", "#{MetaStubs::PAGE_ID}/video_reels"])
    expect(described_class.of(instagram).map(&:path)).to eq(["#{MetaStubs::INSTAGRAM_ID}/media"])
    # Anything about comments or reactions would make Meta refuse the whole request.
    expect(described_class.of(page).first.fields).to eq('id,message,created_time,permalink_url,full_picture')
  end

  it 'reads a post, with or without a picture and a text' do
    first, second, _third, fourth = listed(page, 'posts', 'page_posts')

    expect(first).to have_attributes(id: '100000000000001_1001', type: 'post', caption: 'Winter boots are back', account_name: 'Example Boots',
                                     permalink: 'https://www.facebook.com/100000000000001/posts/1001',
                                     preview_url: 'https://scontent.example.com/boots.jpg', published_at: Time.utc(2026, 12, 20, 10))
    expect(second.preview_url).to be_nil
    expect(fourth.caption).to be_nil
  end

  it 'completes an address given as a path and does not show one that leads elsewhere' do
    posts = listed(page, 'posts', 'page_posts')

    expect(posts[2].permalink).to eq('https://www.facebook.com/100000000000001/posts/1003')
    expect(posts[3].permalink).to be_nil
    addresses = ['javascript:alert(1)', 'http://www.facebook.com/1', 'https://facebook.com@example.com/1', 'https://notfacebook.com/1', 'not an address', nil]
    odd = addresses.map { |address| meta_fixture('page_posts')['data'].first.merge('permalink_url' => address) }
    expect(described_class.new(page, 'posts').publications(odd).map(&:permalink)).to eq([nil] * odd.size)
  end

  it 'names a Reel by its post, completing an id given without the Page, and never by its video' do
    reels = listed(page, 'reels', 'page_reels')

    expect(reels.map(&:id)).to eq(['100000000000001_2001', nil, '100000000000001_1006'])
    expect(reels.map(&:type).uniq).to eq(['reel'])
    expect(reels.first).to have_attributes(caption: 'Lacing in ten seconds', permalink: 'https://www.facebook.com/reel/9001/',
                                           preview_url: 'https://scontent.example.com/lacing.jpg')
    expect(reels.last.published_at).to eq(Time.utc(2026, 11, 30, 10))
  end

  it 'cannot bind anything to a Reel whose post id Meta has not given, and leaves out an unpublished one' do
    reels = listed(page, 'reels', 'page_reels')

    expect(reels.map(&:bindable?)).to eq([true, false, true])
    expect(reels.map(&:listed_id)).to eq(%w[9001 9002 9004])
  end

  it 'knows a Reel among the posts by its address' do
    found = listed(page, 'posts', 'page_posts_second')

    expect(found.map(&:type)).to eq(%w[post reel])
    expect(found.map(&:video_id)).to eq([nil, '9004'])
  end

  it "reads Instagram's posts and Reels, without stories and ads" do
    media = listed(instagram, 'media', 'instagram_media')

    expect(media.map(&:id)).to eq(%w[17900000000000001 17900000000000004 17900000000000005])
    expect(media.map(&:type)).to eq(%w[post reel reel])
    expect(media.map(&:account_name).uniq).to eq(['example.boots'])
    expect(media.map(&:preview_url)).to eq(['https://scontent.example.com/ig-boots.jpg', 'https://scontent.example.com/ig-unboxing.jpg', nil])
    expect(media.map(&:permalink)).to eq(['https://www.instagram.com/p/AAA/', 'https://www.instagram.com/reel/DDD/', nil])
  end

  it 'leaves out what has no id or no date' do
    item = meta_fixture('page_posts')['data'].first

    expect(described_class.new(page, 'posts').publications([item.except('id'), item.merge('created_time' => 'soon'), item.except('created_time')])).to eq([])
  end
end
