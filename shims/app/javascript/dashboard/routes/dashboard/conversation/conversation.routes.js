// Stands in for Chatwoot's conversation.routes.js (kept as
// conversation.routes.chatwoot.js): a folder route also opens a team queue
// (dashboard/inclamo/teamQueues). Chatwoot guards these routes by its saved
// folders; a queue the user may open passes, anything else is left to
// Chatwoot's own guard. The overlay's workspace pages
// (dashboard/inclamo/accountPages) and the Comments section
// (dashboard/inclamo/comments) get their routes after Chatwoot's.
import accountPages from 'dashboard/inclamo/accountPages';
import {
  isTeamQueueId,
  teamQueueAvailable,
} from 'dashboard/inclamo/teamQueues';
import {
  COMMENTS_ROUTE,
  COMMENTS_AGENT_ROUTE,
  COMMENTS_DRAFTS_ROUTE,
  COMMENTS_POST_ROUTE,
} from 'dashboard/inclamo/routes';
import { frontendURL } from 'dashboard/helper/URLHelper';
import chatwoot from './conversation.routes.chatwoot';

const openingTeamQueues = guard => async (to, from, next) => {
  if (isTeamQueueId(to.params.id) && (await teamQueueAvailable(to.params.id))) {
    next();
    return;
  }
  await guard(to, from, next);
};

// Whoever may open a conversation may open the section; what is in it is the
// helpdesk's answer to that member.
const comments = (name, path, view) => ({
  path: frontendURL(`accounts/:accountId/comments${path}`),
  name,
  meta: {
    permissions: [
      'administrator',
      'agent',
      'conversation_manage',
      'conversation_unassigned_manage',
      'conversation_participating_manage',
    ],
  },
  component: () => import('dashboard/inclamo/comments/CommentsWorkspace.vue'),
  props: ({ params, query }) => ({ ...params, view, tiktok: query.tiktok }),
});

export default {
  ...chatwoot,
  routes: [
    ...chatwoot.routes.map(route =>
      route.beforeEnter
        ? { ...route, beforeEnter: openingTeamQueues(route.beforeEnter) }
        : route
    ),
    ...accountPages.map(page => ({
      path: frontendURL(`accounts/:accountId/${page.path}`),
      name: page.name,
      component: page.component,
      meta: { permissions: page.permissions },
    })),
    comments(COMMENTS_ROUTE, ''),
    comments(COMMENTS_POST_ROUTE, '/posts/:postId'),
    comments(COMMENTS_DRAFTS_ROUTE, '/drafts', 'drafts'),
    comments(COMMENTS_AGENT_ROUTE, '/agent', 'agent'),
  ],
};
