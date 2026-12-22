<script setup>
// Above the posts: the Pages and Instagram accounts whose comments are not
// coming in, since when and what to do about it.
import { computed } from 'vue';
import { commentAccounts } from './state';
import { dateTime } from '../format';
import { has, t } from '../i18n';

const reasonOf = account => {
  const key = [account.stopped_reason, account.subscription_error, account.read_error]
    .map(code => `COMMENTS.POSTS.NOT_READ_WHY.${code}`)
    .find(has);
  return key ? t(key) : '';
};

const notices = computed(() =>
  commentAccounts.value.flatMap(account => {
    const { id, name } = account;
    if (account.enabled === false) return [{ id, alert: false, text: t('COMMENTS.POSTS.OFF', { name }), reason: '' }];
    if (account.unread_since) return [{ id, alert: true, text: t('COMMENTS.POSTS.NOT_READ', { name, time: dateTime(account.unread_since) }), reason: reasonOf(account) }];
    if (account.receiving === false) return [{ id, alert: true, text: t('COMMENTS.POSTS.NOT_RECEIVED', { name }), reason: reasonOf(account) }];
    return [];
  })
);
</script>

<template>
  <ul v-if="notices.length" class="flex flex-col gap-2" data-testid="inclamo-comments-notices">
    <li
      v-for="notice in notices"
      :key="notice.id"
      :role="notice.alert ? 'alert' : undefined"
      class="flex flex-col gap-0.5 rounded-md px-3 py-2 text-xs"
      :class="notice.alert ? 'bg-n-amber-3 text-n-amber-11' : 'bg-n-alpha-2 text-n-slate-11'"
      data-testid="inclamo-comments-notice"
    >
      <span class="font-medium">{{ notice.text }}</span>
      <span v-if="notice.reason">{{ notice.reason }}</span>
    </li>
  </ul>
</template>
