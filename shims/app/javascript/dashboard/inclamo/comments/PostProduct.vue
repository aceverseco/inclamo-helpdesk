<script setup>
// The product a post sells: a person picks it once in the store's catalogue,
// and may change or remove it. Until then one the AI agent suggests may be
// confirmed. The choice is the one the page of published posts shows, so a link
// chosen there stands here too. Emits `changed` with the post.
import { computed, ref } from 'vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import ProductSearch from '../components/ProductSearch.vue';
import { commentsApi } from './api';
import { explain, webPage } from './words';
import { explainCatalogue } from '../catalogue';
import { choiceOf, productName, readableLink } from '../publications/publication';
import { t } from '../i18n';

const props = defineProps({
  post: { type: Object, required: true },
});
const emit = defineEmits(['changed']);

const CATALOGUE_ERRORS = ['not_connected', 'connection_broken', 'missing_scope'];

const binding = computed(() => props.post.binding);
const choice = computed(() => choiceOf(binding.value));
const name = computed(() => (choice.value === 'link' ? readableLink(binding.value.url) : productName(binding.value.product)));
const page = computed(() => webPage(binding.value.url || binding.value.product.online_store_url));
// What the team should know before it sends the choice to a commenter.
const note = computed(() => {
  if (choice.value === 'link') return t('SOCIAL_COMMENTS.PRODUCT.IS_LINK');
  const { state, online_store_url: address } = binding.value.product;
  if (state !== 'active') return t(`PUBLICATIONS.PRODUCT.${state}`);
  return address ? '' : t('SOCIAL_COMMENTS.PRODUCT.NO_LINK');
});
const dialog = ref(null);
const busy = ref(false);
const problem = ref('');
const lookup = question => commentsApi.products(question);

const save = async call => {
  if (busy.value) return;
  busy.value = true;
  problem.value = '';
  try {
    const { data } = await call();
    emit('changed', data);
    dialog.value?.close();
  } catch (error) {
    const refusal = error.response?.data;
    problem.value = explain(error, CATALOGUE_ERRORS.includes(refusal?.error) ? explainCatalogue(refusal) : t('SOCIAL_COMMENTS.PRODUCT.FAILED'));
    // Someone else chose meanwhile: theirs is shown, and nothing is written over it unseen.
    if (refusal?.error === 'binding_conflict') {
      emit('changed', { ...props.post, binding: refusal.binding });
      dialog.value?.close();
    }
  } finally {
    busy.value = false;
  }
};
const open = () => {
  problem.value = '';
  dialog.value.open();
};
const confirmProduct = id => save(() => commentsApi.confirmProduct(props.post.id, id, binding.value.revision));
const remove = () => save(() => commentsApi.removeProduct(props.post.id, binding.value.revision));
</script>

<template>
  <section class="flex flex-col gap-1 rounded-md border border-n-weak p-3 text-sm" data-testid="inclamo-post-product">
    <h5 class="mb-0 text-xs font-medium text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.TITLE') }}</h5>
    <div v-if="choice !== 'unbound'" class="flex items-start gap-2" :data-choice="choice">
      <img v-if="webPage(binding.product?.image_url)" :src="webPage(binding.product.image_url)" alt="" class="size-8 shrink-0 rounded object-cover" />
      <div class="flex min-w-0 flex-1 flex-col gap-0.5">
        <a v-if="page" :href="page" target="_blank" rel="noopener noreferrer" class="break-words font-medium text-n-blue-text" data-testid="inclamo-post-product-name">{{ name }}</a>
        <span v-else class="break-words font-medium" data-testid="inclamo-post-product-name">{{ name }}</span>
        <span v-if="note" class="text-xs text-n-slate-11" data-testid="inclamo-post-product-note">{{ note }}</span>
        <span v-if="binding.updated_by" class="text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.CONFIRMED', { name: binding.updated_by.name }) }}</span>
        <span class="flex gap-3">
          <button type="button" class="p-0 text-xs text-n-blue-text disabled:opacity-50" :disabled="busy" data-testid="inclamo-post-product-change" @click="open">{{ t('SOCIAL_COMMENTS.PRODUCT.CHANGE') }}</button>
          <button type="button" class="p-0 text-xs text-n-slate-11 disabled:opacity-50" :disabled="busy" data-testid="inclamo-post-product-remove" @click="remove">{{ t('SOCIAL_COMMENTS.PRODUCT.REMOVE') }}</button>
        </span>
      </div>
    </div>
    <div v-else-if="post.suggested_product" class="flex flex-col gap-1" data-testid="inclamo-post-product-suggested">
      <span class="break-words font-medium" data-testid="inclamo-post-product-suggested-name">{{ post.suggested_product.title || t('SOCIAL_COMMENTS.PRODUCT.SUGGESTED_UNNAMED') }}</span>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.SUGGESTED') }}</p>
      <span class="flex flex-wrap gap-2">
        <Button sm :label="t('SOCIAL_COMMENTS.PRODUCT.CONFIRM')" :disabled="busy" data-testid="inclamo-post-product-confirm" @click="confirmProduct(post.suggested_product.id)" />
        <Button sm faded slate :label="t('SOCIAL_COMMENTS.PRODUCT.OTHER')" :disabled="busy" data-testid="inclamo-post-product-other" @click="open" />
      </span>
    </div>
    <template v-else>
      <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.NONE') }}</p>
      <button type="button" class="self-start p-0 text-xs font-medium text-n-blue-text" data-testid="inclamo-post-product-choose" @click="open">{{ t('SOCIAL_COMMENTS.PRODUCT.CHOOSE') }}</button>
    </template>
    <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11" data-testid="inclamo-post-product-problem">{{ problem }}</p>

    <Dialog ref="dialog" :title="t('SOCIAL_COMMENTS.PRODUCT.PICK_TITLE')" :show-confirm-button="false" :cancel-button-label="t('DIALOG.CLOSE')" overflow-y-auto>
      <div class="flex flex-col gap-2 text-sm text-n-slate-12" data-testid="inclamo-post-product-dialog">
        <p class="mb-0 text-xs text-n-slate-11">{{ t('SOCIAL_COMMENTS.PRODUCT.PICK_INTRO') }}</p>
        <ProductSearch :lookup="lookup" whole-product :chosen-id="binding.product?.id" show-storefront :disabled="busy" @select="({ product }) => confirmProduct(product.id)" />
        <p v-if="problem" role="alert" class="mb-0 text-xs text-n-ruby-11">{{ problem }}</p>
      </div>
    </Dialog>
  </section>
</template>
