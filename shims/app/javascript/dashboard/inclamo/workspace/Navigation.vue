<script setup>
import { computed, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { useSidebarContext } from 'dashboard/components-next/sidebar/provider';
import { useMapGetter } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import {
  getUserPermissions,
  filterItemsByPermission,
} from 'dashboard/helper/permissionsHelper';
import { ASSIGNEE_TYPE_TAB_PERMISSIONS } from 'dashboard/constants/permissions';
import {
  Inbox,
  UserRound,
  UsersRound,
  ChevronDown,
  BookOpen,
  LayoutGrid,
  MessageSquareText,
  MessageCircleQuestion,
  CircleHelp,
  Settings2,
  MoreHorizontal,
  Mail,
  Bell,
  ArrowUpRight,
  Flame,
  Bot,
  TimerOff,
  Truck,
  Ban,
  PackageX,
  Puzzle,
  Undo2,
  ListFilter,
} from 'lucide-vue-next';
import { Button } from '../ui/button';
import {
  DropdownMenu,
  DropdownMenuTrigger,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
} from '../ui/dropdown-menu';
import { t } from '../i18n';
import { useQueueCounts } from './useQueueCounts';
import {
  teamQueues,
  teamQueuesKnown,
  teamQueueRouteId,
  isTeamQueueId,
  notifyTeamQueueUnavailable,
} from '../teamQueues';
import {
  COMMENT_THREADS_ROUTE,
  FOLDER_ROUTE,
  FOLDER_CONVERSATION_ROUTE,
  PUBLIC_TEXTS_ROUTE,
  PUBLICATIONS_ROUTE,
} from '../routes';
const props = defineProps({
  items: { type: Array, required: true },
  collapsed: Boolean,
});
const emit = defineEmits(['help']);
const route = useRoute();
const router = useRouter();
const { isAllowed, resolvePath } = useSidebarContext();
const { accountId, accountScopedRoute } = useAccount();
const currentUser = useMapGetter('getCurrentUser');
const filters = useMapGetter('getChatListFilters');
const stats = useQueueCounts(accountId);
const notifications = useMapGetter('notifications/getUnreadCount');
const primary = computed(() =>
  props.items.find(item => item.name === 'Conversation')
);
const channelGroup = computed(() =>
  primary.value?.children?.find(item => item.name === 'Channels')
);
const channels = computed(() =>
  (channelGroup.value?.children || []).filter(item => isAllowed(item.to))
);
function leaves(items) {
  return items.flatMap(item => {
    if (item.children) return leaves(item.children);
    return item.to && isAllowed(item.to) ? [item] : [];
  });
}

const group = name => props.items.find(item => item.name === name);
const first = name => leaves(group(name) ? [group(name)] : [])[0];
const customers = computed(() => first('Contacts'));
const knowledge = computed(() => first('Portals'));
const publications = computed(() => first(PUBLICATIONS_ROUTE));
const comments = computed(() => first(COMMENT_THREADS_ROUTE));
const publicTexts = computed(() => first(PUBLIC_TEXTS_ROUTE));
const inbox = computed(() => first('Inbox'));
const queues = computed(() =>
  filterItemsByPermission(
    ASSIGNEE_TYPE_TAB_PERMISSIONS,
    getUserPermissions(currentUser.value, Number(accountId.value)),
    item => item.permissions
  ).sort(
    (a, b) =>
      ['all', 'me', 'unassigned'].indexOf(a.key) -
      ['all', 'me', 'unassigned'].indexOf(b.key)
  )
);
const queueNames = { all: 'ALL', me: 'MINE', unassigned: 'UNASSIGNED' };
const queueIcons = { all: Inbox, me: UserRound, unassigned: UsersRound };
const inMainInbox = computed(() =>
  ['home', 'inbox_conversation'].includes(route.name)
);
const activeQueue = computed(
  () => filters.value?.assigneeType || route.query.queue || 'all'
);
const extraGroups = computed(() =>
  props.items
    .filter(
      item =>
        ![
          'Conversation',
          'Contacts',
          'Portals',
          PUBLICATIONS_ROUTE,
          COMMENT_THREADS_ROUTE,
          PUBLIC_TEXTS_ROUTE,
        ].includes(item.name)
    )
    .map(item => ({ ...item, links: leaves([item]) }))
    .filter(item => item.links.length)
);
const websiteWidget = computed(() => extraGroups.value.flatMap(item => item.links).find(item => item.name === 'Settings inclamo_website_widget'));
const views = computed(() =>
  leaves(
    (primary.value?.children || []).filter(
      item => !['All', 'Channels'].includes(item.name)
    )
  )
);
const customerViews = computed(() =>
  leaves(group('Contacts')?.children || []).slice(1)
);
const isCurrent = item =>
  resolvePath(item.to) === route.path || item.activeOn?.includes(route.name);
// Team queues: the account's shared queues, the same for every staff member.
const teamQueueIcons = {
  urgent: Flame,
  ai_handover: Bot,
  overdue: TimerOff,
  delivery: Truck,
  cancellation: Ban,
  damage: PackageX,
  missing_parts: Puzzle,
  return: Undo2,
};
const openFolderId = computed(() =>
  [FOLDER_ROUTE, FOLDER_CONVERSATION_ROUTE].includes(route.name)
    ? route.params.id
    : undefined
);
const teamQueueRows = computed(() =>
  teamQueues.value.map(queue => ({
    ...queue,
    routeId: teamQueueRouteId(queue),
    icon: teamQueueIcons[queue.key] || ListFilter,
    to: accountScopedRoute(FOLDER_ROUTE, { id: teamQueueRouteId(queue) }),
  }))
);
// The queue on screen was hidden by an administrator meanwhile: back to the
// main list, with the same message a stale link gets.
watch(
  () =>
    teamQueuesKnown.value &&
    isTeamQueueId(openFolderId.value) &&
    !teamQueueRows.value.some(row => row.routeId === openFolderId.value),
  gone => {
    if (!gone) return;
    notifyTeamQueueUnavailable();
    router.push(accountScopedRoute('home'));
  }
);
function selectQueue(key) {
  router.push({ ...accountScopedRoute('home'), query: { queue: key } });
}
</script>

<template>
  <nav
    class="inclamo-ref reference-navigation"
    :class="{ collapsed }"
    :aria-label="t('WORKSPACE.HEADING')"
  >
    <div class="nav-heading">{{ t('WORKSPACE.HEADING') }}</div>
    <button
      class="nav-section-title"
      :title="t('WORKSPACE.INBOX')"
      @click="selectQueue(queues[0]?.key || 'me')"
    >
      <Inbox />
      <strong>{{ t('WORKSPACE.INBOX') }}</strong>
      <ChevronDown class="trailing" />
    </button>
    <div class="queue-nav">
      <button
        v-for="item in queues"
        :key="item.key"
        class="nav-row"
        :class="{ selected: inMainInbox && activeQueue === item.key }"
        :aria-current="
          inMainInbox && activeQueue === item.key ? 'page' : undefined
        "
        :title="t(`WORKSPACE.${queueNames[item.key]}`)"
        :data-testid="`inclamo-queue-${item.key}`"
        @click="selectQueue(item.key)"
      >
        <component :is="queueIcons[item.key]" />
        <span>{{ t(`WORKSPACE.${queueNames[item.key]}`) }}</span>
        <span class="nav-count" :title="t('WORKSPACE.OPEN_COUNT')">
          {{ stats?.[item.count] ?? '—' }}
        </span>
      </button>
    </div>
    <div
      v-if="teamQueueRows.length"
      class="queue-nav team-queue-nav"
      role="group"
      :aria-label="t('TEAM_QUEUES.HEADING')"
    >
      <RouterLink
        v-for="item in teamQueueRows"
        :key="item.id"
        :to="item.to"
        class="nav-row"
        :class="{ selected: openFolderId === item.routeId }"
        :aria-current="openFolderId === item.routeId ? 'page' : undefined"
        :title="item.name"
        :data-testid="`inclamo-team-queue-${item.key || item.id}`"
      >
        <component :is="item.icon" />
        <span>{{ item.name }}</span>
        <span class="nav-count" :title="t('TEAM_QUEUES.COUNT')">
          {{ item.count ?? '—' }}
        </span>
      </RouterLink>
    </div>
    <RouterLink
      v-if="customers"
      :to="customers.to"
      class="nav-row standalone"
      :class="{ selected: route.path.includes('/contacts') }"
      :title="t('WORKSPACE.CUSTOMERS')"
    >
      <UsersRound />
      <span>{{ t('WORKSPACE.CUSTOMERS') }}</span>
    </RouterLink>
    <RouterLink
      v-if="knowledge"
      :to="knowledge.to"
      class="nav-row standalone"
      :class="{ selected: route.path.includes('/portals') }"
      :title="t('WORKSPACE.KNOWLEDGE')"
    >
      <BookOpen />
      <span>{{ t('WORKSPACE.KNOWLEDGE') }}</span>
    </RouterLink>
    <RouterLink
      v-if="publications"
      :to="publications.to"
      class="nav-row standalone"
      :class="{ selected: route.name === PUBLICATIONS_ROUTE }"
      :aria-current="route.name === PUBLICATIONS_ROUTE ? 'page' : undefined"
      :title="publications.label"
      data-testid="inclamo-nav-publications"
    >
      <LayoutGrid />
      <span>{{ publications.label }}</span>
    </RouterLink>
    <RouterLink
      v-if="comments"
      :to="comments.to"
      class="nav-row standalone"
      :class="{ selected: route.name === COMMENT_THREADS_ROUTE }"
      :aria-current="route.name === COMMENT_THREADS_ROUTE ? 'page' : undefined"
      :title="comments.label"
      data-testid="inclamo-nav-comments"
    >
      <MessageSquareText />
      <span>{{ comments.label }}</span>
    </RouterLink>
    <RouterLink
      v-if="publicTexts"
      :to="publicTexts.to"
      class="nav-row standalone"
      :class="{ selected: route.name === PUBLIC_TEXTS_ROUTE }"
      :aria-current="route.name === PUBLIC_TEXTS_ROUTE ? 'page' : undefined"
      :title="publicTexts.label"
      data-testid="inclamo-nav-public-texts"
    >
      <MessageCircleQuestion />
      <span>{{ publicTexts.label }}</span>
    </RouterLink>
    <div class="nav-heading channel-heading">
      {{ t('WORKSPACE.CHANNELS') }}
      <span class="channel-count">{{ channels.length }}</span>
    </div>
    <div class="channel-nav">
      <RouterLink
        v-for="item in channels"
        :key="item.name"
        :to="item.to"
        class="nav-row"
        :class="{ selected: isCurrent(item) }"
        :title="item.label"
      >
        <component :is="item.icon" v-if="item.icon" />
        <Mail v-else />
        <span>{{ item.label }}</span>
        <span v-if="item.badgeCount" class="nav-count">
          {{ item.badgeCount }}
        </span>
      </RouterLink>
    </div>
    <div class="nav-spacer" />
    <RouterLink
      v-if="inbox"
      :to="inbox.to"
      class="notification-card"
      :class="{ selected: isCurrent(inbox) }"
    >
      <span class="notification-card-icon"><Bell /></span>
      <span>
        <strong>{{ t('WORKSPACE.NOTIFICATIONS') }}</strong>
        <small>
          {{
            notifications
              ? t('WORKSPACE.NOTIFICATION_COUNT', { count: notifications })
              : t('WORKSPACE.CAUGHT_UP')
          }}
        </small>
      </span>
      <ArrowUpRight />
    </RouterLink>
    <DropdownMenu>
      <DropdownMenuTrigger as-child>
        <Button variant="ghost" class="nav-row" :title="t('WORKSPACE.MORE')">
          <Settings2 />
          <span>{{ t('WORKSPACE.MORE') }}</span>
          <MoreHorizontal class="trailing" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent
        side="right"
        align="end"
        class="reference-navigation-menu"
      >
        <DropdownMenuItem v-if="websiteWidget" as-child><RouterLink :to="websiteWidget.to">{{ t('WEBSITE_WIDGET.WEBSITE_WIDGET') }}</RouterLink></DropdownMenuItem>
        <template v-if="views.length">
          <DropdownMenuLabel>{{ t('WORKSPACE.VIEWS') }}</DropdownMenuLabel>
          <DropdownMenuItem v-for="item in views" :key="item.name" as-child>
            <RouterLink :to="item.to">{{ item.label }}</RouterLink>
          </DropdownMenuItem>
        </template>
        <template v-if="customerViews.length">
          <DropdownMenuLabel>{{ t('WORKSPACE.CUSTOMERS') }}</DropdownMenuLabel>
          <DropdownMenuItem
            v-for="item in customerViews"
            :key="item.name"
            as-child
          >
            <RouterLink :to="item.to">{{ item.label }}</RouterLink>
          </DropdownMenuItem>
        </template>
        <template v-for="item in extraGroups" :key="item.name">
          <DropdownMenuSeparator />
          <DropdownMenuLabel>{{ item.label }}</DropdownMenuLabel>
          <DropdownMenuItem
            v-for="link in item.links"
            :key="link.name"
            as-child
          >
            <RouterLink :to="link.to">{{ link.label }}</RouterLink>
          </DropdownMenuItem>
        </template>
      </DropdownMenuContent>
    </DropdownMenu>
    <button
      class="nav-row help-link"
      :title="t('WORKSPACE.HELP')"
      @click="emit('help')"
    >
      <CircleHelp />
      <span>{{ t('WORKSPACE.HELP') }}</span>
      <kbd>?</kbd>
    </button>
  </nav>
</template>
