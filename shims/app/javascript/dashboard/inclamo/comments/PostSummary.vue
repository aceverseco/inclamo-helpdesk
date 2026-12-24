<script setup>
// What a post is, on its page and on the card beside a conversation: preview,
// caption, when it was published, whether it is an ad, and the post itself.
import { ExternalLink } from 'lucide-vue-next';
import PostPreview from './PostPreview.vue';
import { webPage } from './words';
import { date } from '../format';
import { t } from '../i18n';

defineProps({
  post: { type: Object, required: true },
});
</script>

<template>
  <div class="flex gap-3 text-sm" data-testid="inclamo-post-summary">
    <PostPreview :post="post" />
    <div class="flex min-w-0 flex-1 flex-col gap-1">
      <p class="mb-0 line-clamp-3 whitespace-pre-line break-words" :class="{ 'text-n-slate-11': !post.caption }" :title="post.caption" data-testid="inclamo-post-caption">
        {{ post.caption || t('SOCIAL_COMMENTS.POSTS.NO_CAPTION') }}
      </p>
      <div class="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-n-slate-11">
        <span v-if="post.ad" class="rounded bg-n-alpha-2 px-1.5 py-0.5" data-testid="inclamo-post-ad">{{ t('SOCIAL_COMMENTS.POSTS.AD') }}</span>
        <span v-if="post.posted_at">{{ t('SOCIAL_COMMENTS.POSTS.PUBLISHED', { date: date(post.posted_at) }) }}</span>
        <a
          v-if="webPage(post.permalink)"
          :href="webPage(post.permalink)"
          target="_blank"
          rel="noopener noreferrer"
          class="inline-flex items-center gap-1 text-xs text-n-blue-text"
          data-testid="inclamo-post-open"
        >
          {{ t('SOCIAL_COMMENTS.POSTS.OPEN') }}
          <ExternalLink class="size-3" aria-hidden="true" />
        </a>
      </div>
      <span v-if="post.counts?.older" class="text-xs text-n-slate-11" :title="t('SOCIAL_COMMENTS.POSTS.OLDER_HINT')" data-testid="inclamo-post-older">
        {{ t('SOCIAL_COMMENTS.POSTS.OLDER', { count: post.counts.older }) }}
      </span>
    </div>
  </div>
</template>
