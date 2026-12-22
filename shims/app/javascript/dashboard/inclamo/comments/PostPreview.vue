<script setup>
// A post's picture with the platform's mark on it. The platform's address of
// the picture expires, so without one the mark alone stands in its place.
import { computed, ref, watch } from 'vue';
import { platformIcon, platformName, webPage } from './words';

const props = defineProps({
  post: { type: Object, required: true },
});

const lost = ref(false);
watch(
  () => props.post.preview_url,
  () => {
    lost.value = false;
  }
);
const picture = computed(() => (lost.value ? undefined : webPage(props.post.preview_url)));
</script>

<template>
  <span class="relative flex size-12 shrink-0 items-center justify-center rounded-md bg-n-alpha-2 text-n-slate-11" :title="platformName(post.platform)">
    <template v-if="picture">
      <img :src="picture" alt="" loading="lazy" referrerpolicy="no-referrer" class="size-12 rounded-md object-cover" data-testid="inclamo-post-picture" @error="lost = true" />
      <span class="absolute -bottom-1 -end-1 flex size-5 items-center justify-center rounded-full border border-n-weak bg-n-solid-1">
        <component :is="platformIcon(post.platform)" class="size-3" aria-hidden="true" />
      </span>
    </template>
    <component :is="platformIcon(post.platform)" v-else class="size-5" aria-hidden="true" data-testid="inclamo-post-mark" />
    <span class="sr-only">{{ platformName(post.platform) }}</span>
  </span>
</template>
