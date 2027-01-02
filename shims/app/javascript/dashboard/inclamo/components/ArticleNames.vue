<script setup>
// A sentence that names articles, where each name leads to its article. The
// text has the place {names} for them.
import { computed } from 'vue';
import { t } from '../i18n';

const props = defineProps({
  textKey: { type: String, required: true },
  // [{ id, title, portal, locale }]
  articles: { type: Array, required: true },
});

const around = computed(() => t(props.textKey, { names: '\n' }).split('\n'));
const editor = article => ({ name: 'portals_articles_edit', params: { portalSlug: article.portal, locale: article.locale, articleSlug: article.id } });
</script>

<template>
  <p>
    <span>{{ around[0] }}</span>
    <template v-for="(article, index) in articles" :key="article.id">
      <span v-if="index > 0">{{ ', ' }}</span>
      <RouterLink :to="editor(article)" class="text-n-blue-text underline">{{ article.title }}</RouterLink>
    </template>
    <span>{{ around[1] }}</span>
  </p>
</template>
