<script setup>
// The address of the link chosen for a publication, as the person writes it.
import { linkProblem } from './publication';
import { t } from '../i18n';

defineProps({
  // While it is on its way to the helpdesk. Not disabled: that would drop the keyboard's focus.
  readonly: { type: Boolean, default: false },
  // Whether the editor says that something is wrong; whether it is the address is judged here.
  failed: { type: Boolean, default: false },
});
const url = defineModel({ type: String, required: true });
</script>

<template>
  <div class="flex flex-col gap-1.5">
    <label for="inclamo-publication-url" class="!leading-5">{{ t('PUBLICATIONS.EDITOR.URL_LABEL') }}</label>
    <!-- Not type="url": the browser's own check would speak its own words, in its own language. -->
    <input
      id="inclamo-publication-url"
      v-model="url"
      type="text"
      inputmode="url"
      autocomplete="off"
      autocapitalize="off"
      spellcheck="false"
      class="!mb-0"
      :readonly="readonly"
      :placeholder="t('PUBLICATIONS.EDITOR.URL_PLACEHOLDER')"
      :aria-invalid="Boolean(failed && linkProblem(url.trim()))"
      aria-describedby="inclamo-publication-error inclamo-publication-url-hint"
      data-testid="publication-url"
    />
    <p id="inclamo-publication-url-hint" class="mb-0 text-xs leading-5 text-n-slate-11">{{ t('PUBLICATIONS.EDITOR.URL_HINT') }}</p>
  </div>
</template>
