<script setup>
// The comments of one Page or Instagram account: whether they come in, what
// stands in the way, and the one thing to do about it. Of a finished setup only
// what happens when the AI has no answer can be changed. Where the AI is off for
// comments the team answers them all, and nothing is said of an AI.
import { computed, ref } from 'vue';
import { Button } from '../ui/button';
import NetworkMark from '../publications/NetworkMark.vue';
import ModeList from './ModeList.vue';
import { CHOSEN, loginFor, NO_ANSWER, stateOf } from './source';
import { t } from '../i18n';
import { date } from '../format';

const props = defineProps({
  source: { type: Object, required: true },
  // The id of the element that names the Page.
  pageNameId: { type: String, required: true },
  // Whether the helpdesk takes comments in at all.
  receiver: { type: Boolean, default: false },
  // Whether the installation has a Facebook app to ask Meta with.
  app: { type: Boolean, default: false },
  // Whether the AI may answer comments in this account.
  ai: { type: Boolean, default: false },
  // Whether something is under way on the page, and what of it is this source's.
  busy: { type: Boolean, default: false },
  doing: { type: String, default: '' },
  // What came of the last press, when it is not what was wanted.
  notice: { type: String, default: '' },
});
// press: with the name of the action, one of those below; noAnswer: with one
// of NO_ANSWER.
const emit = defineEmits(['press', 'noAnswer']);

const id = computed(() => `inclamo-comments-${props.source.id}`);
const state = computed(() => stateOf(props.source));
const setup = computed(() => props.source.setup);
// Set up, with nothing against it, and still not known to come in.
const waiting = computed(() => state.value === 'on' && !(props.receiver && setup.value.subscription.status === 'active'));
const lost = computed(() => ['permission', 'reconnect'].includes(state.value));

const label = computed(() => {
  if (waiting.value) return t('COMMENTS.STATES.waiting');
  if (state.value === 'on') return t('COMMENTS.STATES.on', { date: date(setup.value.activated_at) });
  if (lost.value) return t(setup.value ? 'COMMENTS.STATES.stopped' : 'COMMENTS.STATES.no_access');
  return t(`COMMENTS.STATES.${state.value}`);
});
const dot = computed(() => {
  if (state.value === 'off') return 'bg-n-slate-8';
  return state.value === 'on' && !waiting.value ? 'bg-n-teal-9' : 'bg-n-amber-9';
});

const text = computed(() => {
  const { answer, private_messages: messages } = props.source.access;
  if (state.value === 'unread') return props.app ? t('COMMENTS.TEXT.unread') : '';
  if (state.value === 'reconnect' && setup.value && props.ai) return t('COMMENTS.TEXT.reconnect_stopped');
  const words = [];
  if (setup.value && lost.value) words.push(t('COMMENTS.TEXT.stopped'));
  if (state.value === 'reconnect') return [...words, t('COMMENTS.TEXT.reconnect')].join(' ');
  if (state.value === 'failed') words.push(t('COMMENTS.TEXT.failed'));
  if (waiting.value && props.receiver) words.push(t('COMMENTS.TEXT.waiting'));
  if (state.value === 'permission') words.push(t(answer ? 'COMMENTS.TEXT.no_receive' : 'COMMENTS.TEXT.no_access'));
  else if (answer === false) words.push(t('COMMENTS.TEXT.no_answer'));
  // The same withdrawal may have reached private messages: said only when Meta says it has not.
  if (setup.value && messages && (state.value === 'permission' || answer === false)) words.push(t('COMMENTS.TEXT.private'));
  return words.join(' ');
});
const chosen = computed(() => Object.fromEntries(CHOSEN.map(category => [category, setup.value?.modes[category]])));

// The list shows the choice that is being saved, else the one that holds.
const wanted = ref('');
const saving = computed(() => props.doing === 'no_answer');
const noAnswer = computed(() => (saving.value ? wanted.value : setup.value?.no_answer));
const choose = ({ target }) => {
  if (props.busy) {
    target.value = noAnswer.value;
    return;
  }
  wanted.value = target.value;
  emit('noAnswer', wanted.value);
};

// At most one of the first three; a login may stand beside it.
const actions = computed(() =>
  [
    state.value === 'off' && props.receiver && { name: 'setup', words: 'SET_UP', variant: 'default' },
    state.value === 'failed' && { name: 'retry', words: 'RETRY', busyWords: 'RETRYING' },
    props.app && (state.value === 'unread' || (waiting.value && props.receiver)) && { name: 'check', words: 'CHECK', busyWords: 'CHECKING' },
    props.app && loginFor(props.source) && { name: 'login', words: state.value === 'reconnect' ? 'CONNECT' : 'GIVE_ACCESS', busyWords: 'CONNECTING' },
  ].filter(Boolean)
);
</script>

<template>
  <li
    class="flex flex-col gap-3 px-4 py-3.5 outline-none focus-visible:ring-1 focus-visible:ring-inset focus-visible:ring-ui-ring md:flex-row md:items-start md:justify-between md:gap-6"
    tabindex="-1"
    :aria-labelledby="`${id}-name ${pageNameId} ${id}-state`"
    data-testid="comments-source"
    :data-source="source.id"
    :data-state="state"
  >
    <div class="flex min-w-0 flex-col gap-2">
      <div class="flex flex-wrap items-center gap-x-4 gap-y-1">
        <h3 :id="`${id}-name`" class="m-0 inline-flex"><NetworkMark :network="source.network" /></h3>
        <span :id="`${id}-state`" class="inline-flex items-center gap-1.5 text-n-slate-11">
          <span class="size-2 shrink-0 rounded-full" :class="dot" aria-hidden="true" />
          {{ label }}
        </span>
      </div>
      <p v-if="text" :id="`${id}-text`" class="mb-0 max-w-2xl break-words leading-5">{{ text }}</p>
      <p v-if="setup && !ai" class="mb-0 text-n-slate-11" data-testid="comments-team">{{ t('COMMENTS.TEAM.ANSWERS') }}</p>
      <ModeList v-else-if="setup" :modes="chosen" :no-answer="noAnswer" :control="`${id}-no-answer`">
        <span class="flex flex-wrap items-center gap-x-3 gap-y-1">
          <!-- Not disabled while it works: that would drop the keyboard's focus. -->
          <select
            :id="`${id}-no-answer`"
            :value="noAnswer"
            class="!mb-0 min-w-0 truncate aria-disabled:opacity-60 sm:!w-auto"
            :aria-disabled="busy"
            :aria-labelledby="`${id}-no-answer-label ${id}-name ${pageNameId}`"
            data-testid="comments-no-answer"
            @change="choose"
          >
            <option v-for="way in NO_ANSWER" :key="way" :value="way">{{ t(`COMMENTS.NO_ANSWER.WAYS.${way}`) }}</option>
          </select>
          <span role="status">{{ saving ? t('COMMENTS.NO_ANSWER.SAVING') : '' }}</span>
        </span>
      </ModeList>
      <p v-if="notice" role="alert" class="mb-0 max-w-2xl break-words rounded-lg bg-n-amber-3 px-3 py-2.5 leading-5" data-testid="comments-notice">{{ notice }}</p>
    </div>
    <div v-if="actions.length" class="flex shrink-0 flex-wrap gap-2">
      <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
      <Button
        v-for="action in actions"
        :id="`${id}-${action.name}`"
        :key="action.name"
        type="button"
        size="sm"
        :variant="action.variant || 'outline'"
        class="border-solid aria-disabled:opacity-60"
        :aria-disabled="busy"
        :aria-labelledby="`${id}-${action.name} ${id}-name ${pageNameId}`"
        :aria-describedby="text ? `${id}-text` : undefined"
        :data-testid="`comments-${action.name}`"
        @click="emit('press', action.name)"
      >
        {{ t(`COMMENTS.ACTIONS.${doing === action.name && action.busyWords ? action.busyWords : action.words}`) }}
      </Button>
    </div>
  </li>
</template>
