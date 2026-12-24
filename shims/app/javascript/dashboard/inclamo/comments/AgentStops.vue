<script setup>
// What holds the AI agent back in the comments now: which limit it reached or
// what a platform objected to, where, since when and until when. An administrator
// may let it go on before that (`lift`), except where the limit ends by itself.
import Button from 'dashboard/components-next/button/Button.vue';
import { platformName } from './words';
import { dateTime } from '../format';
import { t } from '../i18n';

defineProps({
  stops: { type: Array, required: true },
  isAdmin: { type: Boolean, default: false },
  // The id of the one being lifted.
  lifting: { type: Number, default: null },
  disabled: { type: Boolean, default: false },
});
defineEmits(['lift']);
</script>

<template>
  <section class="flex flex-col gap-2" data-testid="inclamo-ai-stops">
    <h3 class="mb-0 font-medium">{{ t('SOCIAL_COMMENTS.AI.STOPS.TITLE') }}</h3>
    <p v-if="!stops.length" class="mb-0 text-n-slate-11" data-testid="inclamo-ai-stops-none">{{ t('SOCIAL_COMMENTS.AI.STOPS.NONE') }}</p>
    <ul v-else class="flex flex-col gap-2">
      <li
        v-for="stop in stops"
        :key="stop.id"
        class="flex flex-col gap-1 rounded-md border border-solid border-n-weak p-3"
        data-testid="inclamo-ai-stop"
        :data-stop-id="stop.id"
        :data-kind="stop.kind"
      >
        <span v-if="stop.comment_account" class="flex flex-wrap items-baseline gap-x-2">
          <strong class="break-words font-medium">{{ stop.comment_account.name }}</strong>
          <span class="text-xs text-n-slate-11">{{ platformName(stop.comment_account.platform) }}</span>
        </span>
        <p class="mb-0 text-n-amber-11" data-testid="inclamo-ai-stop-reason">
          {{ t(`SOCIAL_COMMENTS.AI.STOPS.KINDS.${stop.kind}`, { platform: platformName(stop.comment_account?.platform) }) }}
        </p>
        <span v-if="stop.post" class="line-clamp-1 break-words text-xs text-n-slate-11">
          {{ t('SOCIAL_COMMENTS.AI.STOPS.POST', { caption: stop.post.caption || t('SOCIAL_COMMENTS.POSTS.NO_CAPTION') }) }}
        </span>
        <span class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.STOPS.UNTIL', { start: dateTime(stop.started_at), end: dateTime(stop.ends_at) }) }}</span>
        <span v-if="stop.comments" class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.STOPS.COMMENTS', { count: stop.comments }) }}</span>
        <template v-if="stop.liftable">
          <Button
            v-if="isAdmin"
            sm
            faded
            slate
            class="self-start"
            :label="t('SOCIAL_COMMENTS.AI.STOPS.LIFT')"
            :is-loading="lifting === stop.id"
            :disabled="disabled"
            data-testid="inclamo-ai-stop-lift"
            @click="$emit('lift', stop)"
          />
          <span v-else class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.STOPS.LIFT_BY_ADMIN') }}</span>
        </template>
      </li>
    </ul>
  </section>
</template>
