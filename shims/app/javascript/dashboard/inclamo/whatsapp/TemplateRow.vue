<script setup>
// One message template in the list: Chatwoot's card, and for a template Meta
// keeps, why it was rejected and a way to delete it.
import { computed } from 'vue';
import TemplateCard from 'dashboard/routes/dashboard/settings/templates/TemplateCard.vue';
import { Button } from '../ui/button';
import { isCloudNumber } from './numbers';
import { rejectionOf } from './templates';
import { t } from '../i18n';

const props = defineProps({
  template: { type: Object, required: true },
});
const emit = defineEmits(['preview', 'remove']);

const ofMeta = computed(() => props.template.inboxes.some(isCloudNumber));
const rejection = computed(() => (ofMeta.value ? rejectionOf(props.template) : ''));
</script>

<template>
  <div class="flex flex-col" :data-template="template.name" data-testid="whatsapp-template">
    <div class="flex items-center gap-2">
      <TemplateCard class="min-w-0 flex-1" :template="template" @preview="emit('preview')" />
      <Button
        v-if="ofMeta"
        type="button"
        variant="ghost"
        size="icon-sm"
        class="shrink-0"
        :title="t('WHATSAPP.TEMPLATES.DELETE_NAMED', { name: template.name })"
        :aria-label="t('WHATSAPP.TEMPLATES.DELETE_NAMED', { name: template.name })"
        data-testid="whatsapp-delete-template"
        @click="emit('remove')"
      >
        <span class="i-lucide-trash-2 size-4" aria-hidden="true" />
      </Button>
    </div>
    <div v-if="rejection" class="pb-4">
      <p class="m-0 break-words rounded-lg bg-n-ruby-3 px-3 py-2 text-sm leading-5 text-n-ruby-11" data-testid="whatsapp-rejection">{{ rejection }}</p>
    </div>
  </div>
</template>
