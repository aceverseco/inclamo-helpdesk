<script setup>
// Chooses the one product or link of a publication, or takes the choice away.
// The choice holds for the whole publication and every buyer; saving it sends
// nothing. The helpdesk is asked for the choice each time the editor opens,
// and a save says which revision the person saw: a choice made by someone
// else meanwhile is shown, never overwritten unseen.
import { computed, nextTick, onBeforeUnmount, ref } from 'vue';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import { useAlert } from 'dashboard/composables';
import { Button } from '../ui/button';
import { Tabs, TabsList, TabsTrigger, TabsContent } from '../ui/tabs';
import ProductSearch from '../components/ProductSearch.vue';
import NetworkMark from './NetworkMark.vue';
import PublicationPreview from './PublicationPreview.vue';
import { publicationsApi } from './publications';
import { choiceOf, linkProblem, productName, readableLink } from './publication';
import { explainCatalogue } from '../catalogue';
import { has, t } from '../i18n';
import { date } from '../format';

const props = defineProps({
  // One publication as the gallery lists it.
  publication: { type: Object, required: true },
  // Whether the store's catalogue can be searched: { available, error, missing_scopes }.
  // Where that is not known, the search itself says why it cannot be.
  catalogue: { type: Object, default: () => ({ available: true }) },
});
// changed: (publication, binding), each time the helpdesk tells the choice.
const emit = defineEmits(['changed', 'close']);

const TITLE_ID = 'inclamo-publication-editor-title';
const CATALOGUE_ERRORS = ['not_connected', 'connection_broken', 'missing_scope'];
// How long another person's choice is in view before a press may replace it:
// the second press of a double click comes sooner than anyone can read.
const CONFLICT_READING_MS = 1_000;

const dialog = ref(null);
const frame = ref(null);
// The choice the helpdesk holds, as this person has seen it; null until read.
const saved = ref(null);
const kind = ref('product');
const product = ref(null);
const url = ref('');
const reading = ref(false);
const writing = ref('');
const error = ref('');
const conflict = ref(null);
// Whether it was shown too short a time ago to have been read.
const unread = ref(false);
let timer = null;
// One opening of the dialog: what arrives after it was closed no longer touches it.
let session = 0;
let opened = false;

// Whether there is a choice to change that the person has seen, and no change on its way.
const ready = computed(() => Boolean(saved.value) && !writing.value && !unread.value);
const bound = computed(() => Boolean(saved.value) && choiceOf(saved.value) !== 'unbound');
const conflictText = computed(() => {
  if (!conflict.value) return '';
  const { updated_by: author, product: theirs, url: link } = conflict.value;
  const who = author ? t('PUBLICATIONS.CONFLICT.BY', { name: author.name }) : t('PUBLICATIONS.CONFLICT.BY_SOMEONE');
  const now = theirs ? productName(theirs) : link && readableLink(link);
  return `${who} ${now ? t('PUBLICATIONS.CONFLICT.NOW', { choice: now }) : t('PUBLICATIONS.CONFLICT.NOW_NOTHING')}`;
});

const explain = failure => {
  const refusal = failure.response?.data;
  if (CATALOGUE_ERRORS.includes(refusal?.error) || failure.response?.status === 502) return explainCatalogue(refusal);
  return t(`PUBLICATIONS.ERRORS.${has(`PUBLICATIONS.ERRORS.${refusal?.error}`) ? refusal.error : 'other'}`);
};

const read = async () => {
  const mine = session;
  const { publication } = props;
  reading.value = true;
  error.value = '';
  try {
    const { data } = await publicationsApi.binding(publication.ref);
    if (mine !== session) return;
    saved.value = data.binding;
    kind.value = data.binding.url ? 'link' : 'product';
    product.value = data.binding.product;
    url.value = data.binding.url || '';
    emit('changed', publication, data.binding);
  } catch (failure) {
    if (mine === session) error.value = explain(failure);
  } finally {
    if (mine === session) reading.value = false;
  }
};

const showConflict = theirs => {
  conflict.value = theirs;
  unread.value = Boolean(theirs);
  clearTimeout(timer);
  if (!theirs) return;
  timer = setTimeout(() => {
    unread.value = false;
  }, CONFLICT_READING_MS);
};

const open = async () => {
  session += 1;
  opened = true;
  saved.value = null;
  product.value = null;
  url.value = '';
  writing.value = '';
  showConflict(null);
  dialog.value.open();
  read();
  await nextTick();
  // Chatwoot's dialog has no name of its own for a screen reader.
  frame.value?.closest('dialog')?.setAttribute('aria-labelledby', TITLE_ID);
};

// Chatwoot's dialog may say twice that it closed.
const closed = async () => {
  if (!opened) return;
  opened = false;
  session += 1;
  // By then the browser has given the focus back to where it was.
  await nextTick();
  emit('close');
};
// A page left with the dialog open does not close it first.
onBeforeUnmount(() => {
  session += 1;
  clearTimeout(timer);
});

const write = async (action, request) => {
  if (!ready.value) return;
  const mine = session;
  const { publication } = props;
  const done = binding => {
    emit('changed', publication, binding);
    useAlert(t(action === 'save' ? 'PUBLICATIONS.SAVED' : 'PUBLICATIONS.REMOVED'));
    if (mine === session) dialog.value.close();
  };
  writing.value = action;
  error.value = '';
  try {
    const { data } = await request(publication.ref, saved.value.revision);
    done(data.binding);
  } catch (failure) {
    const refusal = failure.response?.data;
    const theirs = refusal?.error === 'binding_conflict' ? refusal.binding : null;
    if (action === 'remove' && theirs && choiceOf(theirs) === 'unbound') {
      // Someone else has removed it first: it is as the person wanted it.
      done(theirs);
      return;
    }
    if (theirs) emit('changed', publication, theirs);
    if (mine !== session) {
      // The person has left the dialog: say it where they are.
      useAlert(t('PUBLICATIONS.NOT_SAVED'));
      return;
    }
    if (theirs) saved.value = theirs;
    showConflict(theirs);
    if (!theirs) error.value = explain(failure);
  } finally {
    if (mine === session) writing.value = '';
  }
};

const save = () => {
  // Nothing to judge yet: the choice is still being read, or could not be.
  if (!saved.value) return;
  const link = url.value.trim();
  const problem = kind.value === 'link' ? linkProblem(link) : !product.value && 'one_choice_required';
  if (problem) {
    error.value = t(`PUBLICATIONS.ERRORS.${problem}`);
    return;
  }
  // The address as the browser understood and judged it, not as it was typed:
  // pasted text may hold characters nobody sees.
  const choice = kind.value === 'link' ? { url: new URL(link).href } : { product_id: product.value.id };
  write('save', (ref, revision) => publicationsApi.choose(ref, revision, choice));
};
const remove = () => write('remove', (ref, revision) => publicationsApi.clear(ref, revision));

const lookup = question => publicationsApi.products(props.publication.source, question);
const choose = choice => {
  product.value = { ...choice.product, state: 'active' };
  error.value = '';
};

defineExpose({ open });
</script>

<template>
  <Dialog ref="dialog" width="4xl" :show-cancel-button="false" :show-confirm-button="false" @confirm="save" @close="closed">
    <!-- Edge to edge inside Chatwoot's dialog: the footer stays in view while the rest scrolls. -->
    <div ref="frame" class="-m-6 flex max-h-[calc(100dvh-3rem)] flex-col text-sm text-n-slate-12" data-testid="publication-editor">
      <header class="flex shrink-0 items-center justify-between gap-3 border-b border-n-weak px-5 py-3.5">
        <h3 :id="TITLE_ID" class="text-base font-semibold">{{ t('PUBLICATIONS.EDITOR.TITLE') }}</h3>
        <Button type="button" variant="ghost" size="icon-sm" :title="t('DIALOG.CLOSE')" :aria-label="t('DIALOG.CLOSE')" @click="dialog.close()">
          <span class="i-lucide-x size-4" aria-hidden="true" />
        </Button>
      </header>

      <div class="grid min-h-0 flex-1 overflow-y-auto md:grid-cols-[0.8fr_1.2fr] md:overflow-hidden">
        <section class="flex min-w-0 gap-3 border-n-weak bg-n-slate-2 p-4 max-md:border-b md:flex-col md:overflow-y-auto md:border-e md:p-5" :aria-label="t('PUBLICATIONS.EDITOR.ABOUT')">
          <div class="size-[4.5rem] shrink-0 overflow-hidden rounded-lg md:order-2 md:aspect-square md:h-auto md:w-full">
            <PublicationPreview :publication="publication" />
          </div>
          <div class="contents max-md:flex max-md:min-w-0 max-md:flex-1 max-md:flex-col max-md:gap-1.5">
            <div class="flex min-w-0 items-center justify-between gap-2 md:order-1">
              <NetworkMark :network="publication.network" />
              <span class="min-w-0 truncate text-xs text-n-slate-11" :title="publication.account_name">{{ date(publication.published_at) }} · {{ publication.account_name }}</span>
            </div>
            <p class="mb-0 max-h-24 overflow-y-auto whitespace-pre-line break-words leading-5 text-n-slate-11 md:order-3 md:max-h-none md:overflow-visible" data-testid="publication-caption">
              {{ publication.caption || t('PUBLICATIONS.NO_CAPTION') }}
            </p>
            <a
              v-if="publication.permalink"
              :href="publication.permalink"
              target="_blank"
              rel="noopener noreferrer"
              class="inline-flex items-center gap-1.5 self-start text-xs font-medium text-n-blue-11 hover:underline md:order-4"
            >
              {{ t(`PUBLICATIONS.ORIGINAL.${publication.network}`) }}
              <span class="i-lucide-external-link size-3.5" aria-hidden="true" />
            </a>
          </div>
        </section>

        <section class="flex min-w-0 flex-col gap-4 p-4 md:min-h-[24rem] md:overflow-y-auto md:p-5" :aria-label="t('PUBLICATIONS.EDITOR.CHOICE')">
          <p v-if="reading" role="status" class="mb-0 text-n-slate-11">{{ t('PUBLICATIONS.EDITOR.READING') }}</p>

          <Tabs v-if="saved" v-model="kind" class="flex flex-col gap-4">
            <TabsList class="grid h-10 w-full grid-cols-2 bg-n-slate-3" :aria-label="t('PUBLICATIONS.EDITOR.KIND')">
              <TabsTrigger value="product" class="h-8" :disabled="Boolean(writing)" data-testid="publication-kind-product">{{ t('PUBLICATIONS.EDITOR.PRODUCT') }}</TabsTrigger>
              <TabsTrigger value="link" class="h-8" :disabled="Boolean(writing)" data-testid="publication-kind-link">{{ t('PUBLICATIONS.EDITOR.LINK') }}</TabsTrigger>
            </TabsList>

            <TabsContent value="product" class="mt-0 flex-col gap-3 data-[state=active]:flex">
              <div v-if="product" class="flex items-center gap-3 rounded-lg border border-n-strong bg-n-blue-2 px-3 py-2.5" data-testid="publication-chosen">
                <img v-if="product.image_url" :src="product.image_url" alt="" class="size-10 shrink-0 rounded-md object-cover" />
                <span v-else class="i-lucide-shopping-bag size-5 shrink-0 text-n-slate-11" aria-hidden="true" />
                <span class="flex min-w-0 flex-col">
                  <span class="text-xs text-n-slate-11">{{ t('PUBLICATIONS.EDITOR.CHOSEN') }}</span>
                  <span class="break-words font-medium">{{ productName(product) }}</span>
                  <span v-if="product.state !== 'active'" class="text-xs text-n-amber-11">{{ t(`PUBLICATIONS.PRODUCT.${product.state}`) }}</span>
                </span>
              </div>
              <ProductSearch v-if="catalogue.available" :lookup="lookup" whole-product show-storefront :chosen-id="product?.id" :disabled="Boolean(writing)" @select="choose" />
              <p v-else class="mb-0 rounded-lg bg-n-amber-3 px-3 py-2.5" data-testid="publication-catalogue-problem">
                {{ explainCatalogue(catalogue) }} {{ t('PUBLICATIONS.EDITOR.LINK_STILL_WORKS') }}
              </p>
            </TabsContent>

            <TabsContent value="link" class="mt-0 flex-col gap-1.5 data-[state=active]:flex">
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
                :readonly="Boolean(writing)"
                :placeholder="t('PUBLICATIONS.EDITOR.URL_PLACEHOLDER')"
                :aria-invalid="Boolean(error && linkProblem(url.trim()))"
                aria-describedby="inclamo-publication-error inclamo-publication-url-hint"
                data-testid="publication-url"
                @input="error = ''"
              />
              <p id="inclamo-publication-url-hint" class="mb-0 text-xs leading-5 text-n-slate-11">{{ t('PUBLICATIONS.EDITOR.URL_HINT') }}</p>
            </TabsContent>
          </Tabs>

          <p class="mb-0 mt-auto flex items-start gap-2 rounded-lg bg-n-slate-3 px-3 py-2.5 leading-5 text-n-slate-11">
            <span class="i-lucide-info mt-0.5 size-4 shrink-0" aria-hidden="true" />
            {{ t('PUBLICATIONS.EDITOR.NOTE') }}
          </p>
        </section>
      </div>

      <!-- Beside the buttons that caused them, in view however far the rest is scrolled. -->
      <div v-if="conflict || error" class="flex shrink-0 flex-col gap-2 border-t border-n-weak px-4 pt-3 md:px-5">
        <div v-if="conflict" role="alert" class="flex flex-col gap-1 rounded-lg border border-n-amber-6 bg-n-amber-3 px-3 py-2.5" data-testid="publication-conflict">
          <strong class="break-words font-medium">{{ conflictText }}</strong>
          <span>{{ t('PUBLICATIONS.CONFLICT.WHAT_NOW') }}</span>
        </div>
        <div v-if="error" id="inclamo-publication-error" role="alert" class="flex flex-wrap items-center gap-3 rounded-lg bg-n-ruby-3 px-3 py-2.5 text-n-ruby-11" data-testid="publication-error">
          {{ error }}
          <Button v-if="!saved" type="button" variant="outline" size="sm" class="text-n-slate-12" @click="read">{{ t('PUBLICATIONS.RETRY') }}</Button>
        </div>
      </div>
      <footer class="flex shrink-0 flex-wrap items-center justify-end gap-2 px-4 py-3 md:px-5" :class="{ 'border-t border-n-weak': !conflict && !error }">
        <Button v-if="bound" type="button" variant="ghost" class="me-auto text-n-ruby-11 hover:text-n-ruby-11 aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="publication-remove" @click="remove">
          {{ t(writing === 'remove' ? 'PUBLICATIONS.EDITOR.REMOVING' : 'PUBLICATIONS.EDITOR.REMOVE') }}
        </Button>
        <Button type="button" variant="ghost" data-testid="publication-cancel" @click="dialog.close()">{{ t('PUBLICATIONS.EDITOR.CANCEL') }}</Button>
        <!-- Not disabled while it works: a disabled button would drop the keyboard's focus. -->
        <Button type="submit" class="aria-disabled:opacity-50" :aria-disabled="!ready" data-testid="publication-save">
          {{ t(writing === 'save' ? 'PUBLICATIONS.EDITOR.SAVING' : 'PUBLICATIONS.EDITOR.SAVE') }}
        </Button>
      </footer>
    </div>
  </Dialog>
</template>
