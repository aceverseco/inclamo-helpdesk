<script setup>
// A question to answer before something that cannot be taken back. Closing the
// dialog in any other way is a no.
import { nextTick, onBeforeUnmount, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { Button } from '../../ui/button';

defineProps({
  title: { type: String, required: true },
  text: { type: String, required: true },
  // The words it is about, to be seen once more.
  quote: { type: String, required: true },
  yes: { type: String, required: true },
  no: { type: String, required: true },
});

const TITLE_ID = 'inclamo-comment-confirm-title';
const dialog = ref(null);
const frame = ref(null);
let answer = null;

const settle = agreed => {
  answer?.(agreed);
  answer = null;
};
// Resolves with whether the person agreed.
const ask = async () => {
  // Asked again while it is open: the earlier question gets a no.
  const shown = Boolean(answer);
  settle(false);
  const answered = new Promise(resolve => {
    answer = resolve;
  });
  if (!shown) {
    dialog.value.open();
    await nextTick();
    // Chatwoot's dialog has no name of its own for a screen reader.
    frame.value?.closest('dialog')?.setAttribute('aria-labelledby', TITLE_ID);
  }
  return answered;
};
const agree = () => {
  settle(true);
  dialog.value.close();
};
onBeforeUnmount(() => settle(false));

defineExpose({ ask });
</script>

<template>
  <Dialog ref="dialog" width="md" :show-cancel-button="false" :show-confirm-button="false" @confirm="agree" @close="settle(false)">
    <div ref="frame" class="flex flex-col gap-3 text-sm text-n-slate-12" data-testid="comment-confirm">
      <h3 :id="TITLE_ID" class="m-0 text-base font-semibold">{{ title }}</h3>
      <blockquote class="m-0 line-clamp-3 break-words border-0 border-s-2 border-solid border-n-strong ps-3 text-n-slate-11">{{ quote }}</blockquote>
      <p class="mb-0 leading-5">{{ text }}</p>
      <div class="flex flex-wrap justify-end gap-2 pt-2">
        <Button type="button" variant="ghost" data-testid="comment-confirm-no" @click="dialog.close()">{{ no }}</Button>
        <Button type="submit" variant="destructive" data-testid="comment-confirm-yes">{{ yes }}</Button>
      </div>
    </div>
  </Dialog>
</template>
