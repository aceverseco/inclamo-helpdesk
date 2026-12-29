<script setup>
import { ref } from 'vue';
import { Button } from '../ui/button';
import { manifest, registry, copyLayout } from './registry';
import { t } from '../i18n';
import { useWithoutStore } from '../withoutStore';
const props = defineProps({ modelValue: { type: Object, required: true } });
const emit = defineEmits(['update:modelValue']);
const dragged = ref(null);
const withoutStore = useWithoutStore();
// An account without a store is not shown the widgets about one. A layout that
// has them keeps them, each at its place: once the account has a store they are
// where they were.
const listed = widget => !(widget?.store_only && withoutStore.value);
// The rows of a placement, each with its index in the layout.
const rows = placement =>
  props.modelValue.placements[placement].map((entry, index) => ({ entry, index })).filter(({ entry }) => listed(registry.get(entry.id)));
const change = callback => {
  const next = copyLayout(props.modelValue);
  callback(next.placements);
  emit('update:modelValue', next);
};
// `from` and `to` count the rows. The rows change places among themselves only.
const move = (placement, from, to) => change(placements => {
  const entries = placements[placement];
  const places = rows(placement).map(({ index }) => index);
  if (to < 0 || to >= places.length) return;
  const order = places.map(place => entries[place]);
  order.splice(to, 0, order.splice(from, 1)[0]);
  places.forEach((place, at) => { entries[place] = order[at]; });
});
const drop = (placement, to) => {
  if (dragged.value?.placement === placement) move(placement, dragged.value.index, to);
  dragged.value = null;
};
const remove = (placement, index) => change(placements => placements[placement].splice(index, 1));
const add = widget => change(placements => placements[widget.placement].push({ id: widget.id, collapsed: false }));
const included = id => Object.values(props.modelValue.placements).some(entries => entries.some(entry => entry.id === id));
const offered = placement => manifest.widgets.filter(widget => widget.placement === placement && listed(widget) && !included(widget.id));
</script>
<template>
  <div class="space-y-5" data-testid="widget-layout-editor">
    <section v-for="placement in manifest.placements" :key="placement">
      <h4>{{ t(placement === 'workspace-header' ? 'WIDGETS.HEADER' : 'WIDGETS.SIDEBAR') }}</h4>
      <ol class="space-y-2">
        <li v-for="({ entry, index }, row) in rows(placement)" :key="entry.id"
          class="rounded-md border border-n-weak p-2 flex flex-wrap items-center gap-2"
          draggable="true" @dragstart="dragged = { placement, index: row }" @dragend="dragged = null"
          @dragover.prevent @drop.prevent="drop(placement, row)">
          <span class="flex-1">{{ registry.has(entry.id) ? t(registry.get(entry.id).label) : t('WIDGETS.UNAVAILABLE', { id: entry.id }) }}</span>
          <Button type="button" variant="ghost" size="sm" :disabled="row === 0" :aria-label="t('WIDGETS.UP')" @click="move(placement, row, row - 1)">↑</Button>
          <Button type="button" variant="ghost" size="sm" :disabled="row === rows(placement).length - 1" :aria-label="t('WIDGETS.DOWN')" @click="move(placement, row, row + 1)">↓</Button>
          <label v-if="placement === 'conversation-sidebar'" class="flex gap-1 text-xs">
            <input type="checkbox" :checked="entry.collapsed" @change="change(placements => { placements[placement][index].collapsed = $event.target.checked; })" />
            {{ t('WIDGETS.COLLAPSED') }}
          </label>
          <Button type="button" variant="ghost" size="sm" @click="remove(placement, index)">{{ t('WIDGETS.REMOVE') }}</Button>
        </li>
      </ol>
      <p v-if="!rows(placement).length" class="text-sm text-n-slate-11">{{ t('WIDGETS.EMPTY') }}</p>
      <div v-for="widget in offered(placement)" :key="widget.id" class="flex gap-2 items-center py-2">
        <div class="flex-1 text-sm"><strong>{{ t(widget.label) }}</strong><p>{{ t(widget.description) }}</p></div>
        <Button type="button" variant="outline" size="sm" @click="add(widget)">{{ t('WIDGETS.ADD') }}</Button>
      </div>
    </section>
  </div>
</template>
