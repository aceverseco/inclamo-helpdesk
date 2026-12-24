<script setup>
// Asks before a message template is deleted, at Meta too.
import { nextTick, onDeactivated, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { isCloudNumber } from './numbers';
import { explain, isSurveyOf, templatesApi } from './templates';
import { t } from '../i18n';

defineProps({
  // The account's inboxes, whose satisfaction surveys use templates of their own.
  inboxes: { type: Array, required: true },
});
const emit = defineEmits(['deleted']);

const dialog = ref(null);
const frame = ref(null);
const template = ref(null);
const busy = ref(false);
const error = ref('');
// A mark of its own for each time the question is asked, null while it is
// closed: an answer that comes later is not about what it shows by then.
let opening = null;

const open = async one => {
  template.value = one;
  error.value = '';
  busy.value = false;
  opening = {};
  dialog.value.open();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  frame.value?.closest('dialog')?.setAttribute('aria-label', t('WHATSAPP.TEMPLATES.DELETE_TITLE'));
};
// The settings frame keeps a page it has left, and would leave the dialog open.
onDeactivated(() => opening && dialog.value?.close());

const remove = async () => {
  if (busy.value) return;
  const asked = opening;
  busy.value = true;
  error.value = '';
  const { id, name, inboxes } = template.value;
  try {
    await templatesApi.remove({ inboxId: inboxes.find(isCloudNumber).id, id, name });
    if (asked === opening) dialog.value?.close();
    useAlert(t('WHATSAPP.TEMPLATES.DELETED', { name }));
    emit('deleted');
  } catch (failure) {
    if (asked === opening) error.value = explain(failure);
    else useAlert(t('WHATSAPP.TEMPLATES.NOT_DONE', { name, reason: explain(failure) }));
  } finally {
    if (asked === opening) busy.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialog"
    type="alert"
    :title="t('WHATSAPP.TEMPLATES.DELETE_TITLE')"
    :confirm-button-label="t('WHATSAPP.TEMPLATES.DELETE')"
    :cancel-button-label="t('WHATSAPP.TEMPLATES.CANCEL')"
    :is-loading="busy"
    @confirm="remove"
    @close="opening = null"
  >
    <div ref="frame" class="flex flex-col gap-3 text-sm leading-5 text-n-slate-12" data-testid="whatsapp-delete-dialog">
      <p class="mb-0 break-all font-medium">{{ template.name }}</p>
      <p class="mb-0">{{ t('WHATSAPP.TEMPLATES.DELETE_EFFECT') }}</p>
      <p class="mb-0">{{ t('WHATSAPP.TEMPLATES.DELETE_NAME') }}</p>
      <p v-if="isSurveyOf(inboxes, template.name)" class="mb-0 font-medium">{{ t('WHATSAPP.TEMPLATES.DELETE_SURVEY') }}</p>
      <p v-if="error" role="alert" class="mb-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2.5 text-n-ruby-11">{{ error }}</p>
    </div>
  </Dialog>
</template>
