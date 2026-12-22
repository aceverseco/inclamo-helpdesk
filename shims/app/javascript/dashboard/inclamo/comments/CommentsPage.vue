<script setup>
// The Comments section: the posts with their counters and, for the post that is
// open (`postId`), its commenters' conversations. A conversation opens in
// Chatwoot's own view, with CommentSection beside it.
import { t } from '../i18n';

defineProps({
  accountId: { type: [Number, String], required: true },
  postId: { type: [Number, String], default: undefined },
});
</script>

<template>
  <section class="inclamo-ref flex h-full w-full flex-col" data-testid="inclamo-comments">
    <h1 class="px-6 py-4 text-xl font-medium">{{ t('COMMENTS.POSTS.TITLE') }}</h1>
  </section>
</template>
