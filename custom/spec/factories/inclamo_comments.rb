# frozen_string_literal: true

# The Comments section's records (capability social-comments). Every id, name
# and text is made up.
FactoryBot.define do
  factory :inclamo_comment_account, class: 'Inclamo::CommentAccount' do
    account
    platform { 'facebook' }
    # Never MetaCommentsStubs::PAGE_ID.
    sequence(:external_id) { |n| "1000000001#{format('%05d', n)}" }
    name { 'Example Store' }
    started_at { 1.day.ago }
    confirmed_at { 1.day.ago }

    trait :instagram do
      platform { 'instagram' }
      sequence(:external_id) { |n| "1784000000#{format('%05d', n)}" }
      name { 'example.store' }
    end

    # With the inbox of its comments, as an account that is on has it.
    trait :with_inbox do
      after(:create) { |record| Inclamo::Comments::Mapping.create_inbox!(record) }
    end
  end

  factory :inclamo_comment_post, class: 'Inclamo::CommentPost' do
    comment_account factory: %i[inclamo_comment_account with_inbox]
    account { comment_account.account }
    sequence(:external_id) { |n| "#{comment_account.external_id}_#{n}" }
    caption { 'Our new desk lamp' }
    permalink { 'https://www.facebook.com/example/posts/1' }
    posted_at { 2.days.ago }
    active_at { 2.days.ago }
  end

  # A commenter's thread with its contact and conversation, made as the section
  # makes it.
  factory :inclamo_comment_thread, class: 'Inclamo::CommentThread' do
    transient do
      sequence(:commenter_id) { |n| "5000000000#{format('%05d', n)}" }
      commenter_name { 'Jamie Example' }
      commented_post { association(:inclamo_comment_post) }
    end

    initialize_with { Inclamo::Comments::Mapping.find_or_create_thread!(commented_post, author_id: commenter_id, author_name: commenter_name) }
    to_create { |record| record }
  end

  factory :inclamo_comment, class: 'Inclamo::Comment' do
    thread factory: :inclamo_comment_thread
    post { thread ? thread.post : association(:inclamo_comment_post) }
    account { post.account }
    platform { post.platform }
    sequence(:external_id) { |n| "#{post.external_id}_#{n}" }
    author_id { thread&.author_id }
    author_name { 'Jamie Example' if thread }
    text { 'How much is the lamp?' if thread }
    written_at { 1.hour.ago }
    first_read_at { Time.current }

    # Only counted on its post's card.
    trait :counted_only do
      thread { nil }
    end

    # Written by the store's own account.
    trait :own do
      own { true }
      author_id { post.comment_account.external_id }
      author_name { 'Example Store' }
      text { 'Thank you!' }
    end
  end

  factory :inclamo_comment_action, class: 'Inclamo::CommentAction' do
    comment factory: :inclamo_comment
    account { comment.account }
    kind { 'hide' }
  end
end
