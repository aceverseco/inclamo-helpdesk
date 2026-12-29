<script setup>
// The code of a website inbox's chat and the button that copies it. A browser
// may refuse to copy: then the button does not say "Copied" and the code is
// selected, ready for the person's own copy.
import { computed, ref, watch } from 'vue';
import { copyTextToClipboard } from 'shared/helpers/clipboard';
import { Button } from '../ui/button';
import { t } from '../i18n';
import { chatCode } from './chatCode';

const props = defineProps({
  websiteToken: { type: String, required: true },
  // Whether a refusal is also said in words.
  sayRefused: { type: Boolean, default: false },
});

const block = ref(null);
const copied = ref(false);
const refused = ref(false);
const code = computed(() => chatCode(props.websiteToken));
// Another inbox's code was not copied yet.
watch(code, () => {
  copied.value = false;
  refused.value = false;
});

const select = () => {
  const selection = window.getSelection();
  selection.removeAllRanges();
  selection.selectAllChildren(block.value);
};

const copy = async () => {
  copied.value = false;
  refused.value = false;
  try {
    await copyTextToClipboard(code.value);
    copied.value = true;
  } catch {
    refused.value = true;
    select();
  }
};
</script>

<template>
  <pre ref="block" class="chat-code" data-testid="chat-code">{{ code }}</pre>
  <Button type="button" variant="outline" data-testid="chat-code-copy" @click="copy">
    {{ copied ? t('WEBSITE_WIDGET.COPIED') : t('WEBSITE_WIDGET.COPY_INSTALLATION_CODE') }}
  </Button>
  <p v-if="refused && sayRefused" role="alert" class="text-n-ruby-11" data-testid="chat-code-refused">{{ t('WEBSITE_WIDGET.CODE_NOT_COPIED') }}</p>
</template>

<style scoped>
.chat-code {
  white-space: pre-wrap;
  overflow-wrap: anywhere;
  padding: 16px;
  background: rgb(var(--inclamo-field));
  border-radius: 12px;
  font-size: 11px;
}
</style>
