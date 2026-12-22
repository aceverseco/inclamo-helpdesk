<script setup>
// Beside the reply box of a conversation of comments, in place of the
// recipient: what is sent from there is published under the post.
import { Globe } from 'lucide-vue-next';
import { t } from '../i18n';
</script>

<template>
  <span class="inclamo-ref mx-2 inline-flex min-w-0 items-center gap-1 text-xs font-medium text-n-amber-11" data-testid="inclamo-public-reply">
    <Globe class="size-3.5 shrink-0" aria-hidden="true" />
    <span>{{ t('COMMENTS.CARD.PUBLIC_REPLY') }}</span>
  </span>
</template>
