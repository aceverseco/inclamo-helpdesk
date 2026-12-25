<script setup>
// The frame every order action shares: a confirmation that sends one action
// with one id, and says plainly how it ended.
import { ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import InclamoAPI from '../api';
import { t } from '../i18n';
import { newActionId } from '../format';
import { sending, leftUnanswered, answered, sameUnanswered } from '../unanswered';

const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  title: { type: String, required: true },
  confirmLabel: { type: String, required: true },
  canConfirm: { type: Boolean, default: true },
  // Returns { action_name, order_id, params, address } for the request.
  build: { type: Function, required: true },
  // What a refusal for want of the right says; by default, the order-actions role.
  notAllowedText: { type: String, default: '' },
  // The order, the customer or the presets as the panel shows them, for an action
  // that gives money or goods: until they are read again, the same is not given twice.
  about: { type: [Object, Array], default: null },
});

const emit = defineEmits(['done', 'opened', 'refused']);

const dialog = ref(null);
const actionId = ref('');
const busy = ref(false);
const message = ref('');
const settled = ref(false);
// The request sent with this id, while how it ended is not known. It may
// have reached the store, so it is sent again exactly as it was, and the
// form cannot be changed meanwhile: a change would not be what the store did.
const sent = ref(null);
// The other conversation in which an earlier attempt is still open, when this one was refused for it.
const elsewhere = ref(null);
// `about` when the dialog was opened: a panel read again behind the dialog was not seen yet.
let shown = null;

// `earlier` is an attempt at this action that is still open: it is sent again
// under its own id, instead of a second one beside it.
const open = (earlier = null) => {
  actionId.value = earlier?.action_id || newActionId();
  busy.value = false;
  message.value = '';
  settled.value = false;
  sent.value = earlier && { action_name: earlier.action, order_id: earlier.order_id, params: earlier.again.params, action_id: earlier.action_id };
  elsewhere.value = null;
  shown = props.about;
  emit('opened');
  dialog.value.open();
};

const explain = record => {
  if (record.outcome === 'running') return t('DIALOG.RUNNING');
  if (record.outcome === 'unknown' || record.outcome === 'pending') return t('DIALOG.UNKNOWN');
  if (record.refusal === 'not_allowed') return props.notAllowedText || t('DIALOG.NOT_ALLOWED');
  if (record.store_message) return t('DIALOG.FAILED', { message: record.store_message });
  const key = `ORDER.WHY_NOT.${record.refusal}`;
  return t(key) === key ? t('DIALOG.FAILED_PLAIN') : t(key, { scopes: '' });
};

const submit = async () => {
  // What was sent before does not depend on the form any more.
  if (busy.value || settled.value || !(props.canConfirm || sent.value)) return;
  busy.value = true;
  message.value = '';
  elsewhere.value = null;
  if (!sent.value) {
    const request = props.build();
    sent.value = { ...request, action_id: sameUnanswered(props.conversationId, request, shown) || actionId.value };
  }
  const id = sent.value.action_id;
  sending(props.conversationId, sent.value, props.about);
  try {
    const { data } = await InclamoAPI.performAction(props.conversationId, sent.value);
    if (['accepted', 'refused'].includes(data.outcome)) answered(id);
    else leftUnanswered(id, props.about);
    if (data.outcome === 'accepted') {
      dialog.value.close();
      emit('done', data);
      return;
    }
    message.value = explain(data);
    // Running and unknown are final for this dialog; a refusal may be corrected and sent with a new id.
    // Pending: an earlier send of this id is still at the store, so the same id may be sent again.
    settled.value = !['refused', 'pending'].includes(data.outcome);
    if (data.outcome === 'refused') {
      actionId.value = newActionId();
      sent.value = null;
      const held = data.result?.open_attempt?.conversation_id;
      elsewhere.value = held && String(held) !== String(props.conversationId) ? held : null;
      emit('refused', data);
    } else emit('done', data);
  } catch (error) {
    // No answer at all: the same request is kept, so trying again cannot act twice.
    leftUnanswered(id, props.about);
    message.value = t('DIALOG.UNKNOWN');
  } finally {
    busy.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialog"
    :title="title"
    :confirm-button-label="confirmLabel"
    :cancel-button-label="t('DIALOG.CLOSE')"
    :is-loading="busy"
    :disable-confirm-button="!(canConfirm || sent) || settled"
    overflow-y-auto
    @confirm="submit"
  >
    <div class="flex flex-col gap-3 text-sm text-n-slate-12" data-testid="inclamo-action-dialog">
      <fieldset class="flex min-w-0 flex-col gap-3" :disabled="Boolean(sent)" data-testid="inclamo-action-form">
        <slot />
      </fieldset>
      <p v-if="message" class="p-2 rounded-md bg-n-ruby-3 text-n-ruby-11" data-testid="inclamo-action-message">
        {{ message }}
        <router-link
          v-if="elsewhere"
          :to="{ name: 'inbox_conversation', params: { conversation_id: elsewhere } }"
          class="block underline"
          data-testid="inclamo-action-elsewhere"
          @click="dialog.close()"
        >
          {{ t('DIALOG.OPEN_CONVERSATION') }}
        </router-link>
      </p>
      <p v-if="sent && !busy && !settled" class="text-xs text-n-slate-11" data-testid="inclamo-action-sent-as-is">
        {{ t('DIALOG.SENT_AS_IS') }}
      </p>
    </div>
  </Dialog>
</template>
