<script setup>
// The AI agent in the comments of the account: the switch, what holds it back,
// how many comments it took, and what it does with each kind of comment. An
// administrator changes it, everybody else reads it.
import { computed, ref } from 'vue';
import { useAccount } from 'dashboard/composables/useAccount';
import { useAdmin } from 'dashboard/composables/useAdmin';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import AgentMode from './AgentMode.vue';
import AgentStops from './AgentStops.vue';
import { agentFailed, agentOverview, agentWorks, loadAgent, showAgent } from './agent';
import { changedBy } from './agentWords';
import { commentsApi } from './api';
import { commentAccounts, isConnectedTiktok } from './state';
import { explain } from './words';
import { AI_AGENT_ROUTE, COMMENTS_ROUTE } from '../routes';
import { t } from '../i18n';

const props = defineProps({
  accountId: { type: [Number, String], required: true },
});

const { accountScopedRoute } = useAccount();
const { isAdmin } = useAdmin();

// What is being saved, and what was not: 'switch', 'stop:7' or a category.
const busy = ref('');
const problem = ref({});

const state = computed(() => {
  if (agentOverview.value) return 'ready';
  return agentFailed.value ? 'failed' : 'loading';
});
// Without an agent there is nothing to turn on.
const canSwitch = computed(() => isAdmin.value && agentOverview.value.available);
const needed = computed(() => agentOverview.value.modes[0]?.drafts.needed);
const lifting = computed(() => (busy.value.startsWith('stop:') ? Number(busy.value.slice(5)) : null));
// TikTok accounts whose public replies do not say yet where to buy.
const unsaid = computed(() => commentAccounts.value.filter(one => isConnectedTiktok(one) && one.enabled && !one.where_to_buy).map(one => one.name));

const save = async (what, call) => {
  if (busy.value) return;
  busy.value = what;
  problem.value = {};
  try {
    const { data } = await call();
    showAgent(data);
  } catch (error) {
    problem.value = { what, text: explain(error, t('SOCIAL_COMMENTS.AI.SETTINGS.SAVE_FAILED')) };
    // Somebody else may have changed it meanwhile.
    await loadAgent(props.accountId);
  } finally {
    busy.value = '';
  }
};
const turn = event => {
  const enabled = event.target.checked;
  // It shows what the helpdesk has until that answers.
  event.target.checked = agentOverview.value.enabled;
  save('switch', () => commentsApi.switchAgent(enabled));
};
const lift = stop => save(`stop:${stop.id}`, () => commentsApi.liftStop(stop.id));
const change = (category, changes) => save(category, () => commentsApi.setMode(category, changes));
const problemOf = what => (problem.value.what === what ? problem.value.text : '');
</script>

<template>
  <div class="flex h-full min-w-0 flex-col" data-testid="inclamo-ai-settings" :data-state="state">
    <RouterLink :to="accountScopedRoute(COMMENTS_ROUTE)" class="px-4 pt-3 text-sm text-n-blue-text lg:hidden" data-testid="inclamo-ai-back">
      {{ t('SOCIAL_COMMENTS.POSTS.BACK') }}
    </RouterLink>
    <header class="border-b border-n-weak px-4 py-4">
      <h2 class="mb-0 text-base font-medium">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.TITLE') }}</h2>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.INTRO') }}</p>
      <p v-if="!isAdmin" class="mb-0 text-xs text-n-slate-11" data-testid="inclamo-ai-read-only">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.READ_ONLY') }}</p>
    </header>

    <div class="min-h-0 flex-1 overflow-y-auto">
      <div v-if="state === 'loading'" class="flex justify-center p-8">
        <Spinner :size="24" class="text-n-brand" />
        <span class="sr-only">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.LOADING') }}</span>
      </div>
      <div v-else-if="state === 'failed'" role="alert" class="flex flex-col items-start gap-2 p-4 text-sm" data-testid="inclamo-ai-settings-failed">
        <span>{{ t('SOCIAL_COMMENTS.AI.SETTINGS.LOAD_FAILED') }}</span>
        <Button sm faded slate :label="t('SOCIAL_COMMENTS.AI.RETRY')" data-testid="inclamo-ai-settings-retry" @click="loadAgent(accountId)" />
      </div>

      <div v-else class="flex max-w-3xl flex-col gap-6 px-4 py-4 text-sm">
        <section class="flex flex-col gap-1">
          <label class="mb-0 flex items-center justify-between gap-4">
            <span class="font-medium">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.SWITCH') }}</span>
            <span class="flex shrink-0 items-center gap-2">
              <span class="text-xs text-n-slate-11" data-testid="inclamo-ai-switch-state">
                {{ busy === 'switch' ? t('SOCIAL_COMMENTS.AI.SETTINGS.SAVING') : t(agentWorks ? 'SOCIAL_COMMENTS.AI.STATES.ON' : 'SOCIAL_COMMENTS.AI.STATES.OFF') }}
              </span>
              <input
                v-if="canSwitch"
                type="checkbox"
                role="switch"
                class="mb-0"
                :checked="agentOverview.enabled"
                :aria-checked="String(agentOverview.enabled)"
                :disabled="Boolean(busy)"
                data-testid="inclamo-ai-switch"
                @change="turn"
              />
            </span>
          </label>
          <template v-if="!agentOverview.available">
            <p class="mb-0 text-n-slate-11" data-testid="inclamo-ai-not-connected">
              {{ t('SOCIAL_COMMENTS.AI.SETTINGS.NOT_CONNECTED') }}
              <template v-if="!isAdmin">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.CONNECT_BY_ADMIN') }}</template>
            </p>
            <RouterLink v-if="isAdmin" :to="accountScopedRoute(AI_AGENT_ROUTE)" class="self-start text-n-blue-text" data-testid="inclamo-ai-connect">
              {{ t('SOCIAL_COMMENTS.AI.SETTINGS.CONNECT') }}
            </RouterLink>
          </template>
          <p v-else class="mb-0 text-n-slate-11" data-testid="inclamo-ai-switch-note">{{ agentWorks ? t('SOCIAL_COMMENTS.AI.SETTINGS.ON') : t('SOCIAL_COMMENTS.AI.SETTINGS.OFF') }}</p>
          <span v-if="changedBy(agentOverview)" class="text-xs text-n-slate-11" data-testid="inclamo-ai-switch-changed">{{ changedBy(agentOverview) }}</span>
          <p v-if="problemOf('switch')" role="alert" class="mb-0 text-n-ruby-11" data-testid="inclamo-ai-switch-problem">{{ problemOf('switch') }}</p>
        </section>

        <template v-if="agentWorks">
          <div class="flex flex-col gap-1">
            <AgentStops :stops="agentOverview.stops" :is-admin="isAdmin" :lifting="lifting" :disabled="Boolean(busy)" @lift="lift" />
            <p v-if="problem.what?.startsWith('stop:')" role="alert" class="mb-0 text-n-ruby-11" data-testid="inclamo-ai-stop-problem">{{ problem.text }}</p>
          </div>

          <section class="flex flex-col gap-2" data-testid="inclamo-ai-turns">
            <h3 class="mb-0 font-medium">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.TURNS') }}</h3>
            <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.TURNS_INTRO') }}</p>
            <div v-for="one in agentOverview.turns" :key="one.kind" class="flex flex-col gap-1" data-testid="inclamo-ai-turn" :data-kind="one.kind">
              <span class="h-1 w-full max-w-60 overflow-hidden rounded-full bg-n-alpha-2" aria-hidden="true">
                <span
                  class="block h-full rounded-full"
                  :class="one.used >= one.limit ? 'bg-n-amber-9' : 'bg-n-brand'"
                  :style="{ width: `${Math.min(100, (one.used / one.limit) * 100)}%` }"
                />
              </span>
              <span class="text-xs">{{ t(`SOCIAL_COMMENTS.AI.SETTINGS.TURN_KINDS.${one.kind}`, { used: one.used, limit: one.limit }) }}</span>
            </div>
          </section>
        </template>

        <section class="flex flex-col gap-1" data-testid="inclamo-ai-modes">
          <h3 class="mb-0 font-medium">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.MODES_TITLE') }}</h3>
          <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.AI.SETTINGS.MODES_INTRO', { count: needed }) }}</p>
          <p v-if="unsaid.length && isAdmin" class="mb-0 text-xs text-n-amber-11" data-testid="inclamo-ai-where-to-buy">
            {{ t('SOCIAL_COMMENTS.AI.SETTINGS.WHERE_TO_BUY', { names: unsaid.join(', ') }) }}
          </p>
          <ul>
            <AgentMode
              v-for="mode in agentOverview.modes"
              :key="mode.category"
              :mode="mode"
              :is-admin="isAdmin"
              :saving="busy === mode.category"
              :disabled="Boolean(busy)"
              :problem="problemOf(mode.category)"
              @change="change(mode.category, $event)"
            />
          </ul>
        </section>
      </div>
    </div>
  </div>
</template>
