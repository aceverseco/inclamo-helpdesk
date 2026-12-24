<script setup>
// Above the posts: the way to the AI agent's drafts that wait for a decision,
// and to its settings with how it stands now.
import { computed } from 'vue';
import { useAccount } from 'dashboard/composables/useAccount';
import { agentOverview, draftsWaiting } from './agent';
import { COMMENTS_AGENT_ROUTE, COMMENTS_DRAFTS_ROUTE } from '../routes';
import { t } from '../i18n';

defineProps({
  // The open one: 'drafts', 'agent' or none.
  view: { type: String, default: undefined },
});

const { accountScopedRoute } = useAccount();

const state = computed(() => {
  if (!agentOverview.value) return '';
  if (!agentOverview.value.available) return 'NOT_CONNECTED';
  if (!agentOverview.value.enabled) return 'OFF';
  return agentOverview.value.stops.length ? 'STOPPED' : 'ON';
});
</script>

<template>
  <nav class="flex flex-col gap-1 text-sm" :aria-label="t('SOCIAL_COMMENTS.AI.LINK_AGENT')" data-testid="inclamo-ai-links">
    <RouterLink
      :to="accountScopedRoute(COMMENTS_DRAFTS_ROUTE)"
      class="flex items-center justify-between gap-2 rounded-md px-2 py-1.5 hover:bg-n-alpha-1"
      :class="{ 'bg-n-alpha-2': view === 'drafts' }"
      :aria-current="view === 'drafts' ? 'page' : undefined"
      data-testid="inclamo-ai-drafts-link"
    >
      <span>{{ t('SOCIAL_COMMENTS.AI.LINK_DRAFTS') }}</span>
      <span
        v-if="draftsWaiting"
        class="shrink-0 rounded-full px-2 py-0.5 text-xs"
        :class="draftsWaiting === '0' ? 'text-n-slate-11' : 'bg-n-brand font-medium text-white'"
        data-testid="inclamo-ai-drafts-count"
      >{{ draftsWaiting }}</span>
    </RouterLink>
    <RouterLink
      :to="accountScopedRoute(COMMENTS_AGENT_ROUTE)"
      class="flex items-center justify-between gap-2 rounded-md px-2 py-1.5 hover:bg-n-alpha-1"
      :class="{ 'bg-n-alpha-2': view === 'agent' }"
      :aria-current="view === 'agent' ? 'page' : undefined"
      data-testid="inclamo-ai-settings-link"
    >
      <span>{{ t('SOCIAL_COMMENTS.AI.LINK_AGENT') }}</span>
      <span
        v-if="state"
        class="shrink-0 text-xs"
        :class="{ 'text-n-teal-11': state === 'ON', 'text-n-amber-11': state === 'STOPPED', 'text-n-slate-11': ['OFF', 'NOT_CONNECTED'].includes(state) }"
        data-testid="inclamo-ai-state"
        :data-state="state"
      >{{ t(`SOCIAL_COMMENTS.AI.STATES.${state}`) }}</span>
    </RouterLink>
  </nav>
</template>
