# meta-post-bindings

Behavior contract for this source revision.

One product or web link chosen for a published Facebook or Instagram post or Reel, before anyone has asked about it. The guide is [posts-and-reels.md](../../posts-and-reels.md).

A source is a Facebook Page connected as an inbox, or the Instagram account linked to that Page. A publication is one published post or Reel of a source.

### Requirement: Published posts have a source-scoped gallery

The gallery SHALL show only already published posts and Reels of the sources whose inbox the signed-in member can access, each once, with its source, date, preview, caption, link to the original and chosen product or link. A preview that is missing or does not load SHALL be replaced by a placeholder. The gallery SHALL offer filters by source and by choice (none, product, link), a search and the publications beyond the first page. A source that cannot be read SHALL be named with what is wrong while the others stay usable; where only a new authorization helps, an administrator SHALL be able to connect the Page again from that notice, and an agent SHALL be told to ask one. A member without access to any source SHALL see no gallery entry in the navigation, and a request about a source or publication outside a member's access SHALL be answered as for one that does not exist. Viewing or refreshing SHALL only read from Meta: it SHALL NOT import conversations, send messages or choose a product or link by itself.

#### Scenario: Two posts with identical captions

- **WHEN** a second post appears with the same caption and picture as a post that has a link chosen
- **THEN** the new post appears without a choice, the first keeps its link, and a scheduled item that is not published yet stays absent

#### Scenario: Partial access

- **WHEN** one source can no longer be read while another remains connected
- **THEN** the gallery names the unavailable source and what is wrong with it, the working source remains usable, and a member without access to a source learns nothing about it

### Requirement: Staff choose one current product or link

A member who can access the source's inbox SHALL be able to choose one product of the connected store, found by title or SKU, or enter one absolute HTTP or HTTPS link without a user name or password, and to replace or remove the choice. The editor SHALL show the source, picture and caption throughout. The server SHALL check a product with the store before saving it, SHALL refuse an invalid choice without changing the existing one, and SHALL save a link without a store and without opening the link. An account without a store (`account-without-store`) SHALL be offered the link only. A Reel whose post id Meta has not given yet SHALL be shown without the possibility to choose.

#### Scenario: Choose a product before the first question

- **WHEN** an operator finds a product by its SKU and saves it for a post nobody has asked about
- **THEN** the card shows that product, also after a reload, and a second member with access sees the same choice

#### Scenario: Invalid choice

- **WHEN** an operator submits a product and a link together, an address that is not a web link, a product the store does not have, or a choice for a post outside their access
- **THEN** the change is refused, the existing choice stays, and a caller without access learns neither that choice nor anything of the store

#### Scenario: Catalogue unavailable

- **WHEN** an account that has a store, or may get one, has none whose catalogue the helpdesk can read
- **THEN** the product option explains the problem and a valid link can still be saved

### Requirement: One binding applies to the entire publication

A publication SHALL have one choice within its account, network and source, the same for every member who opens it. A change based on an older state SHALL be refused, SHALL NOT overwrite the newer choice and SHALL show it. An open gallery SHALL take over a change made elsewhere without a reload. Saving, replacing or removing a choice SHALL NOT send anything to anyone.

#### Scenario: Replacement while another editor is open

- **WHEN** one operator replaces the product with a link while another has the editor of the same post open, and the other then saves
- **THEN** the later save is refused and shows the link, both operators' galleries show the link, and nothing is sent

#### Scenario: Remove the selection

- **WHEN** a member removes the current link
- **THEN** the post returns to the list without a choice, other posts keep theirs, and nothing is sent
