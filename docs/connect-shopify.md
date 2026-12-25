# Connecting a Shopify store

The helpdesk reads and changes orders through a **custom app of your own**: an
app you create for your store, that only your store can install. Nothing is
installed from the Shopify App Store and no third party sits between your store
and your helpdesk.

The steps below were followed on a development store on 2026-11-05. Shopify
moves things around; where a label differs, look for the same idea.

## 1. Create the app

Since January 2026 custom apps are created in Shopify's **Dev Dashboard**, not
in the store's admin.

1. Open the Dev Dashboard (dev.shopify.com) and go to **Apps**.
2. **Create app**, then **Create app manually**.
3. **App name**: anything you will recognise, for example "Helpdesk".
4. **App URL**: the address of your helpdesk. Clear **Embed app in Shopify
   admin**: the helpdesk is not shown inside Shopify.
5. **Scopes**: paste this list.

   ```
   read_customers,read_orders,write_orders,write_draft_orders,read_products,read_locations,read_merchant_managed_fulfillment_orders,write_customers,write_order_edits,write_discounts
   ```

6. **Create app**, then **Release**.

What each scope is for:

| Scope | Needed for | Without it |
| --- | --- | --- |
| `read_customers` | finding the customer of a conversation by email or phone | the store cannot be connected |
| `read_orders` | showing orders | the store cannot be connected |
| `write_orders` | cancelling, refunding, changing the shipping address | those three actions are unavailable |
| `write_draft_orders` | sending a free replacement; a new order with a payment link | the replacement and the new order are unavailable |
| `read_products` | sending a free replacement; searching the catalogue for a new order, and for the product of a post in [Posts & Reels](posts-and-reels.md) | the replacement and the new order are unavailable; a post can be given only a link |
| `read_locations` | putting refunded items back in stock | a refund still works; the items stay out of stock |
| `read_merchant_managed_fulfillment_orders` | putting refunded items back in stock | a refund still works; the items stay out of stock |
| `write_customers` | changing a customer's tags and note | the customer's tags and note are shown but cannot be changed |
| `write_order_edits` | changing the items of an order that has not fully shipped (adding a product also needs `read_products`) | editing items is unavailable |
| `write_discounts` | creating a discount code from a preset for the reply | "Discount code" is unavailable |

When you approve `read_locations`, Shopify describes it as access to your
locations and to the store owner's phone number and physical address. The
helpdesk reads only which location a refunded item goes back to.

`write_customers` lets an app change everything about your customers. The
helpdesk uses it for one thing only: adding and removing a customer's tags and
replacing the customer's note.

Only the first two scopes are required. You can leave out the others and add
them later: the panel shows orders with the first two alone, and names the
missing scope next to each action it cannot offer.

## 2. Choose custom distribution

Open the app's **Distribution** and choose **Custom distribution**, then enter
your store's domain (`your-store.myshopify.com`) and generate the install link.

**Do not skip this step.** Until a distribution method is chosen, Shopify
refuses the app the store's orders, draft orders and customers. The helpdesk
then does not connect and tells you that the store refuses the app its orders.

Shopify refuses only what exists. On a store with no orders yet, an app
without a distribution method connects, and the panel starts saying that
Shopify refuses the app once the first customer or order appears. Choose
custom distribution, then press "Check again".

The choice cannot be undone, and the app can then be installed on that one
store only. That is what you want here.

## 3. Install the app on your store

Use the install link from the previous step, or the app's **Install** button,
and confirm the access the app asks for.

## 4. Copy the credentials

In the app's **Settings** you find the **Client ID** and the **Client secret**.
The secret is a password to your store's orders: do not send it by email or
chat.

## 5. Connect the store in the helpdesk

1. Sign in to the helpdesk as an administrator and open any conversation.
2. In the sidebar on the right, open **Orders** and press **Connect Shopify**.
3. Enter the store's domain, the Client ID and the Client secret, and press
   **Connect**.

The helpdesk checks the credentials against your store before saving anything,
and tells you what is wrong when it cannot connect:

| Message | What to do |
| --- | --- |
| The app must be installed on the store first. | Do step 3. |
| The store refused these credentials. | Copy the Client ID and secret again. |
| The app lacks required access: … | Add the named scope (see "Changing scopes"). |
| Enter the store's domain in the form your-store.myshopify.com. | Use the `myshopify.com` domain, not your shop's public address. |
| Encryption must be configured on this installation… | Set the three `ACTIVE_RECORD_ENCRYPTION_…` keys of the installation; the secret is never stored unencrypted. |

The secret is stored encrypted and is never shown again. The helpdesk asks
Shopify for a fresh access token every day by itself.

## 6. Decide who may act on orders

Every agent who can see a conversation sees the customer's orders.
Cancelling, refunding, changing an address, sending a replacement, creating
a new order and editing an order's items are for administrators, and for the agents you allow: **Orders → Who can act on
orders**. A new agent is not allowed until you switch it on.

Every action asks for confirmation and leaves a private note in the
conversation with the agent's name. Every attempt, refused ones included, is
kept on record.

## 7. Put products and discount codes into replies

At the top of the **Orders** section, also when the contact is not a customer
of the store, an agent finds two buttons. Neither sends anything: the text goes
into the reply the agent is writing, at the cursor, and the agent sends it.

- **Insert product** (any agent; needs `read_products`): search the catalogue
  by title or SKU and pick a product. Its name, price and link in your online
  store go into the reply. In email and the website chat the name is the link;
  in channels that show plain text the address is written out. A product that is
  not published in your online store is marked so and goes in without a link.
- **Discount code** (needs `write_discounts`): the agent picks one of the
  discounts you set up, and the store creates a new code for it. The agent
  cannot change the discount or the code's text. Every code leaves a private
  note in the conversation with the agent's name, the discount and the expiry.

Set the discounts up in **Settings → Discount codes**:

- Each preset has a name agents see, a percentage or an amount off the whole
  order, how many days the code lasts (leave it empty for a code that never
  expires), how many times it can be used, and for whom: **this customer only**
  (the customer the conversation is matched to; the preset is not offered when
  there is none) or **anyone** (each buyer once).
- Below the presets, switch on **May give discounts** for the agents you allow.
  This is separate from who may act on orders. Administrators always may.

Changing or removing a preset does not change codes already given.

## Changing scopes

In the Dev Dashboard create a **new version** of the app with the new list of
scopes and release it. Then open the app from your store's admin (**Settings →
Apps**): Shopify asks you to approve the new access. Back in the helpdesk press
**Orders → Check again**.

## Connected through the Inclamo app

On a hosted helpdesk whose account was made for your store by the Inclamo app
(the app you install from your store's admin), none of the steps above is
needed: the connection page reads **Connected through the Inclamo app**. The
helpdesk asks the Inclamo app for a short-lived key to your store, renews it by
itself, and calls your store with it; the Inclamo app's own credentials never
reach the helpdesk. Behavior contract:
[app-store-access](behavior/app-store-access/spec.md).

- **What the helpdesk can do** is what you gave the Inclamo app at your store,
  among the scopes of step 1. An action whose scope the app does not have is
  shown as unavailable, with "the Inclamo app does not have this permission at
  your store". To give it, approve the permission for the Inclamo app in your
  store's admin, then press **Check again**.
- **The connection is the app's.** It cannot be removed here, pointed at
  another store or replaced with an app of your own. Any member can see which
  store is connected, its scopes and when it was last checked; administrators
  can press **Check again**, which asks the app for a new key.
- **If the Inclamo app does not answer** for a while, nothing changes as long
  as the helpdesk's current key works (up to an hour). After that the Orders
  section says the store's data is temporarily unavailable and comes back by
  itself once the app answers; the connection is not called broken.
- **If the Inclamo app was removed from your store**, the Orders section says
  so. Install the app again in Shopify and press **Check again**. Earlier order
  actions and their notes stay.
- If the app says it does not know your account for the store, contact support.

## An older custom app with a permanent token

If your store still has a custom app created in the store's admin before 2026,
choose "Older custom app" in the connect dialog and enter its Admin API access
token. For such apps Shopify gives customers' names, emails, phones and
addresses only on some plans; where it does not, the helpdesk connects in a
*limited mode*: orders are found by order number only, names and addresses are
not shown, and the shipping address cannot be changed. Creating an app as in
steps 1 and 2 lifts that.

## Things to know

- **Sixty days.** Shopify lets an app see the orders of the last 60 days. Older
  orders are not listed; open them in Shopify.
- **Refunds and stock.** A refund puts back into stock only items that have not
  shipped. Returning shipped items to a location is done in Shopify.
- **Replacements.** A replacement is a new order with a total of zero: the
  items you keep, fully discounted, shipping free, to the address of the
  original order. Stock is taken when it is created. Units already refunded or
  taken off the order are not offered, and a cancelled order has no
  replacement.
- **Shopify did not confirm.** When Shopify's answer to a refund, to a
  cancellation with a refund or to a replacement is lost, the order shows
  "Outcome unknown", and another one of that order is refused until it is
  known how the first ended. Open the same action again in that conversation:
  it sends the same request, which Shopify carries out at most once.
- **The helpdesk did not answer.** When its answer does not reach the browser,
  confirm the same again: a refund, a replacement, a new order, an added item
  or a discount code is still made once. Another amount or other items are a
  new request, and so is anything confirmed after the panel has refreshed: it
  shows by then what was done.
- **New orders.** From a conversation an agent can build an order for its
  customer: products from your catalogue (searched by title or SKU), one
  discount for the whole order (a percentage or an amount), a shipping charge
  and a note. "Order again" on one of the customer's orders starts from its
  items. Shopify calculates the totals before anything is created. The order
  is created in Shopify as an unpaid draft for the customer and their default
  address, tagged `inclamo-helpdesk`; it becomes an order when the customer
  pays through its payment link. The agent chooses how the link reaches the
  customer: Shopify emails its own invoice (your invoice template; only when
  the customer has an email), or the link is put into the reply the agent is
  writing. The helpdesk never marks an order as paid and never takes a
  payment. Until it is paid, the panel lists it under "Awaiting payment" with
  its payment link (the five newest). Unpaid ones stay among your drafts in
  Shopify (**Orders → Drafts**) until you delete them. Each carries a metafield
  `inclamo.action_id`, by which the helpdesk recognises a draft it created when
  Shopify's answer was lost. Uses `write_draft_orders` and `read_products`;
  not offered in the limited mode.
- **Editing items.** On an order that is not cancelled and still has items
  to ship, an agent can change the quantity of an unshipped item, take it off,
  or add a product from your catalogue. Shipped items stay as they are.
  Shopify calculates the new total before anything is saved, and the agent
  sees what it means: the customer owes more, money is due back, or nothing
  changes. Units taken off go back to stock. Saving refunds nothing: when
  money is due back, the refund dialog opens with that amount. When the
  customer owes more, Shopify can email an invoice for it (only when the order
  has an email); when the agent has Shopify notify the customer of the change,
  its email already carries the invoice, and no second one is sent. Shopify
  refuses to let the helpdesk edit some orders, for example one another app
  created directly; the dialog then shows Shopify's reason. Uses
  `write_order_edits`, and `read_products` to add a product.
- **Removing the connection** deletes the credentials from the helpdesk. Notes
  and the record of past actions stay.
