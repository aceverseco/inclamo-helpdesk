# Posts & Reels

The published posts and Reels of the connected Facebook Pages and of the
Instagram accounts linked to them, in one gallery, where the team chooses the
product or the web link each of them is about. It can be done before anyone has
asked: the choice belongs to the post, not to a conversation. The behavior is
described in
[behavior/meta-post-bindings/spec.md](behavior/meta-post-bindings/spec.md).

This page is for the operator of an installation and for the merchant's team.

## 1. What the page shows, and who sees it

**Posts & Reels** stands in the workspace navigation of every member who has a
Facebook Page inbox: an administrator sees the Pages of the whole account, an
agent those whose inbox they work in. A member taken out of an inbox no longer
sees its posts, nor the choices made for them. An Instagram account is shown
through the Page it is linked to; one connected without a Page is not.

A card shows the picture, the caption, the account, the date, a link to the
original and the chosen product or link. The list can be narrowed to one
account, to the posts without a choice, with a product or with a link, and
searched by the caption, the link or the product's title. Scheduled posts,
stories and ads are not shown.

## 2. Choosing a product or a link

A post has one choice, the same for everyone who opens it:

- a **product** of the connected Shopify store, found by title or SKU. The
  store's app needs `read_products` (see [connect-shopify.md](connect-shopify.md)).
  The product must be active and not a gift card;
- or a **link**, any `http` or `https` address without a user name or password.
  It needs no store. The helpdesk keeps the address and never opens it. An
  account made for a website that has no store
  ([account-without-store](behavior/account-without-store/spec.md)) is offered
  only this.

Where the comments under posts come into the helpdesk ([Comments](meta-comments.md)),
the same choice is shown and made beside them.

The choice can be replaced or removed at any time. When two people edit the same
post, the later save is refused and shows what the other has chosen. An open
gallery takes over the others' changes by itself, every 20 seconds.

A Reel can be listed before Meta has given it a post id. Such a Reel is shown,
and a product or link can be chosen once the id is there.

## 3. What it uses at Meta

Nothing new is asked for: the page works with the permissions requested when
the Page is connected, `pages_read_engagement` for the Page's posts and Reels
and `instagram_basic` for the Instagram account's.

When a source cannot be read, the page says so and shows the others:

| What the page says | What to do |
| --- | --- |
| The account has to be connected again | An administrator presses **Connect again** beside it and logs in to Facebook as someone who manages the Page |
| Meta does not let the helpdesk read the posts | An administrator presses **Connect again** and accepts every permission |
| Meta limits how often the account can be read | Refresh a little later |
| Meta did not give the posts | Refresh a little later |

It also says when a Page's posts were read but its Reels were not.

**Connect again** asks for the same permissions as connecting a Page. One login
serves the Page and its Instagram account, and the inbox keeps its
conversations. The button needs the installation's Facebook app (`FB_APP_ID`);
where there is none, the page says so instead.

## 4. What is kept, and what never happens

The helpdesk stores only the choice: which post of which account, the product's
id or the link, who changed it last and when. Posts, captions and pictures are
not stored. What was read from Meta is remembered for a minute; **Refresh** asks
Meta again. The browser loads the pictures from Meta's own addresses, which
expire: a picture that no longer loads becomes a placeholder until the next
refresh.

Opening the page, refreshing it and saving a choice send nothing to anyone. The
page only reads from Meta: it publishes, changes and deletes nothing there,
brings no comments or conversations into the helpdesk, and never chooses a
product by itself, not even for a post with the same words and picture as
another.

## 5. Limits

- Meta lists about 600 posts of a Page per year; a post it does not list cannot
  be found here.
- The gallery shows 24 posts at a time, newest first.
- An Instagram account that was moved to another Page stays visible to the
  members of the inbox of its earlier Page until that Page is connected again
  with another Instagram account, or its inbox is removed.
- A search or a filter looks through the posts in steps. When it stops before
  the end, the page says which date it has reached and offers to go on.

## 6. Testing without Meta

The end-to-end tests (`e2e/tests/meta-post-bindings.spec.mjs`, one test per
scenario of the contract) run against a stand-in for Meta's Graph API,
`e2e/stand-in-meta/server.mjs`. It gives the lists of posts, Reels and Instagram
media page by page, refuses what Meta refuses, and records every request, so
that the tests can check that nothing but reading took place. The stack points
the helpdesk at it with `INCLAMO_META_GRAPH_URL`, honoured only with
`INCLAMO_E2E=1`. The Pages, their tokens and the posts are invented; the
products are those of the development store.

The stand-in has tests of its own:
`node --test e2e/stand-in-meta/server.test.mjs`.
