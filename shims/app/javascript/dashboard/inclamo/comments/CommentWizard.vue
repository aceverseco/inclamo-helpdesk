<script setup>
// Turns on the comments of one source, in two steps: who sends the replies and
// what happens when the AI has none, and a look at the whole choice. A person
// checks every reply, and the team gets what the AI cannot answer, unless the
// administrator chooses otherwise this time, for this source and, where the AI
// sends, for each kind of comment. Nothing is sent before the last button.
// Where the AI is off for comments there is nothing to choose: one look at what
// begins, and the same careful choice is sent for the day it is switched on.
import { computed, nextTick, onBeforeUnmount, onDeactivated, reactive, ref, watch } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../ui/button';
import NetworkMark from '../publications/NetworkMark.vue';
import ModeList from './ModeList.vue';
import WizardChoice from './WizardChoice.vue';
import { commentsApi } from './comments';
import { CHOSEN, explain, FIXED, NO_ANSWER } from './source';
import { t } from '../i18n';

const props = defineProps({
  // Whether the AI may answer comments in this account.
  ai: { type: Boolean, default: false },
  // Called with (source, refusal): the source as the helpdesk has it now, and
  // why it is not what this person asked for, if it is not. Not an event: that
  // would be lost when the answer comes after the page was left.
  settled: { type: Function, required: true },
});
// unsure: the helpdesk did not say how the source stands after the last press.
const emit = defineEmits(['unsure', 'close']);

const TITLE_ID = 'inclamo-comments-wizard-title';
const STEP_ID = 'inclamo-comments-wizard-step';
const QUESTION_ID = 'inclamo-comments-wizard-question';
const ERROR_ID = 'inclamo-comments-wizard-error';
const ALWAYS_ID = 'inclamo-comments-wizard-always';
// How long the choice is in view before a press may confirm it: the second
// press of a double click on Continue comes sooner than anyone can read.
const READING_MS = 1_000;

const dialog = ref(null);
const frame = ref(null);
const question = ref(null);
const source = ref(null);
const step = ref(1);
const sending = ref('draft');
const ticks = reactive({});
const noAnswer = ref(NO_ANSWER[0]);
const unread = ref(false);
const saving = ref(false);
const error = ref('');
let timer = null;
// One opening of the dialog: what arrives after it was closed no longer touches it.
let session = 0;
let opened = false;

// The list of accounts may change while the dialog is open.
const choosing = computed(() => props.ai && step.value === 1);
const chosen = computed(() => {
  const way = category => (props.ai && sending.value === 'automatic' && ticks[category] ? 'automatic' : 'draft');
  return Object.fromEntries(CHOSEN.map(category => [category, way(category)]));
});
const unanswered = computed(() => (props.ai ? noAnswer.value : NO_ANSWER[0]));
const heading = computed(() => {
  if (!props.ai) return t('COMMENTS.TEAM.ANSWERS');
  return t(choosing.value ? 'COMMENTS.WIZARD.WHO' : 'COMMENTS.WIZARD.REVIEW');
});
const ready = computed(() => !saving.value && !unread.value);

// The ticks belong to the choice they were made under.
watch(sending, () => {
  CHOSEN.forEach(category => {
    ticks[category] = false;
  });
  error.value = '';
});

const show = async number => {
  step.value = number;
  error.value = '';
  unread.value = number === 2;
  clearTimeout(timer);
  timer = setTimeout(() => {
    unread.value = false;
  }, READING_MS);
  await nextTick();
  // The button that was pressed is gone; the step is read out from its question.
  question.value?.focus();
};

const open = async one => {
  session += 1;
  opened = true;
  source.value = one;
  sending.value = 'draft';
  [noAnswer.value] = NO_ANSWER;
  CHOSEN.forEach(category => {
    ticks[category] = false;
  });
  saving.value = false;
  dialog.value.open();
  await show(props.ai ? 1 : 2);
  // Chatwoot's dialog has no name of its own for a screen reader.
  frame.value?.closest('dialog')?.setAttribute('aria-labelledby', TITLE_ID);
};
const close = () => dialog.value.close();

// Chatwoot's dialog may say twice that it closed.
const closed = async () => {
  if (!opened) return;
  opened = false;
  session += 1;
  // By then the browser has given the focus back to where it was.
  await nextTick();
  emit('close');
};
// The settings frame keeps a page it has left, and would leave the dialog open.
onDeactivated(() => opened && close());
onBeforeUnmount(() => {
  session += 1;
  clearTimeout(timer);
});

const next = async () => {
  if (sending.value === 'automatic' && !CHOSEN.some(category => ticks[category])) {
    error.value = t('COMMENTS.WIZARD.CHOOSE');
    await nextTick();
    frame.value?.querySelector('input[type="checkbox"]')?.focus();
    return;
  }
  show(2);
};

const confirm = async () => {
  if (!ready.value) return;
  const mine = session;
  saving.value = true;
  error.value = '';
  try {
    const { data } = await commentsApi.setUp(source.value.id, chosen.value, unanswered.value);
    props.settled(data.source, null);
    if (mine === session) close();
  } catch (failure) {
    const refusal = failure.response?.data;
    if (refusal?.source) {
      props.settled(refusal.source, explain(failure));
      if (mine === session) close();
      return;
    }
    emit('unsure');
    // Whoever has left the dialog is told where they are.
    if (mine === session) error.value = explain(failure);
    else useAlert(explain(failure));
  } finally {
    if (mine === session) saving.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" width="xl" :show-cancel-button="false" :show-confirm-button="false" @confirm="choosing ? next() : confirm()" @close="closed">
    <!-- Edge to edge inside Chatwoot's dialog: the buttons stay in view while the rest scrolls. -->
    <div v-if="source" ref="frame" class="-m-6 flex max-h-[calc(100dvh-3rem)] flex-col text-sm text-n-slate-12" data-testid="comments-wizard">
      <header class="flex shrink-0 items-center justify-between gap-3 border-b border-n-weak px-5 py-3.5">
        <h3 :id="TITLE_ID" class="m-0 flex min-w-0 flex-wrap items-center gap-x-3 gap-y-1 text-base font-semibold">
          {{ t('COMMENTS.WIZARD.TITLE') }}
          <NetworkMark :network="source.network" />
          <span class="min-w-0 break-words text-xs font-medium text-n-slate-11">{{ source.name }}</span>
        </h3>
        <Button type="button" variant="ghost" size="icon-sm" :title="t('DIALOG.CLOSE')" :aria-label="t('DIALOG.CLOSE')" @click="close">
          <span class="i-lucide-x size-4" aria-hidden="true" />
        </Button>
      </header>

      <div class="flex min-h-0 flex-1 flex-col gap-4 overflow-y-auto p-5">
        <div class="flex flex-col gap-1">
          <span v-if="ai" :id="STEP_ID" class="text-xs text-n-slate-11">{{ t('COMMENTS.WIZARD.STEP', { step }) }}</span>
          <h4 :id="QUESTION_ID" ref="question" tabindex="-1" :aria-describedby="ai ? STEP_ID : undefined" class="m-0 text-base font-semibold outline-none">
            {{ heading }}
          </h4>
        </div>

        <template v-if="choosing">
          <fieldset class="m-0 flex min-w-0 flex-col gap-3 border-0 p-0" :aria-labelledby="QUESTION_ID">
            <WizardChoice
              v-for="way in ['draft', 'automatic']"
              :key="way"
              v-model="sending"
              name="inclamo-comments-sending"
              :value="way"
              :title="t(`COMMENTS.WIZARD.WAYS.${way}`)"
              :hint="t(`COMMENTS.WIZARD.HINTS.${way}`)"
              :test-id="`comments-mode-${way}`"
            >
              <fieldset v-if="way === 'automatic' && sending === way" class="m-0 ms-7 flex min-w-0 flex-col gap-2 border-0 p-0" :aria-describedby="error ? ERROR_ID : undefined">
                <legend class="mb-2 p-0 text-sm font-medium">{{ t('COMMENTS.WIZARD.WHICH') }}</legend>
                <label v-for="category in CHOSEN" :key="category" class="!mb-0 flex cursor-pointer items-start gap-2.5 font-normal !leading-5">
                  <input v-model="ticks[category]" type="checkbox" class="!m-0 !mt-0.5 !size-4 shrink-0" :data-testid="`comments-category-${category}`" @change="error = ''" />
                  {{ t(`COMMENTS.CATEGORIES.${category}`) }}
                </label>
              </fieldset>
            </WizardChoice>
            <p class="mb-0 leading-5 text-n-slate-11">{{ t('COMMENTS.WIZARD.NO_AI') }}</p>
          </fieldset>

          <fieldset class="m-0 flex min-w-0 flex-col gap-3 border-0 p-0" :aria-describedby="ALWAYS_ID">
            <legend class="mb-3 p-0 text-base font-semibold">{{ t('COMMENTS.NO_ANSWER.TITLE') }}</legend>
            <WizardChoice
              v-for="way in NO_ANSWER"
              :key="way"
              v-model="noAnswer"
              name="comments-no-answer"
              :value="way"
              :title="t(`COMMENTS.NO_ANSWER.WAYS.${way}`)"
              :hint="t(`COMMENTS.NO_ANSWER.HINTS.${way}`)"
              :test-id="`comments-no-answer-${way}`"
            />
            <p :id="ALWAYS_ID" class="mb-0 leading-5 text-n-slate-11">{{ t('COMMENTS.NO_ANSWER.ALWAYS') }}</p>
          </fieldset>
        </template>

        <template v-else>
          <ModeList v-if="ai" :modes="{ ...chosen, ...FIXED }" :no-answer="noAnswer" />
          <p v-else class="mb-0 leading-5" data-testid="comments-team">{{ t('COMMENTS.TEAM.BEGINS') }}</p>
          <p class="mb-0 flex items-start gap-2 rounded-lg bg-n-slate-3 px-3 py-2.5 leading-5 text-n-slate-11">
            <span class="i-lucide-info mt-0.5 size-4 shrink-0" aria-hidden="true" />
            {{ t('COMMENTS.WIZARD.PRIVATE') }}
          </p>
        </template>
      </div>

      <!-- Beside the button that caused it, in view however far the rest is scrolled. -->
      <p v-if="error" :id="ERROR_ID" role="alert" class="mx-5 mb-0 shrink-0 rounded-lg bg-n-ruby-3 px-3 py-2.5 leading-5 text-n-ruby-11" data-testid="comments-wizard-error">{{ error }}</p>
      <footer class="flex shrink-0 flex-wrap items-center justify-end gap-2 px-5 py-3.5">
        <Button v-if="ai && step === 2" type="button" variant="ghost" class="me-auto aria-disabled:opacity-50" :aria-disabled="saving" data-testid="comments-back" @click="saving || show(1)">{{ t('COMMENTS.WIZARD.BACK') }}</Button>
        <Button type="button" variant="ghost" data-testid="comments-cancel" @click="close">{{ t('COMMENTS.WIZARD.CANCEL') }}</Button>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button v-if="choosing" key="next" type="submit" data-testid="comments-next">{{ t('COMMENTS.WIZARD.NEXT') }}</Button>
        <Button v-else key="confirm" type="submit" class="aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="comments-confirm">
          {{ t(saving ? 'COMMENTS.WIZARD.STARTING' : 'COMMENTS.WIZARD.START') }}
        </Button>
      </footer>
    </div>
  </Dialog>
</template>
