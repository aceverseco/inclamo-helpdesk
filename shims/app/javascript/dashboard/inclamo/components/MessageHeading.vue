<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
// `edited`: that the message was corrected on another platform, in words.
const props = defineProps({ name: String, createdAt: Number, edited: String });
const { locale } = useI18n();
const date = computed(() => new Date(props.createdAt * 1000));
const time = computed(() =>
  new Intl.DateTimeFormat(locale.value, {
    hour: 'numeric',
    minute: '2-digit',
  }).format(date.value)
);
</script>
<template>
  <div class="inclamo-message-heading" :class="{ 'flex-wrap': edited }">
    <strong>{{ name }}</strong
    ><time :datetime="date.toISOString()">{{ time }}</time>
    <span v-if="edited" data-testid="inclamo-message-edited">{{ edited }}</span>
  </div>
</template>
