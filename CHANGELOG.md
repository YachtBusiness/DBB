# Changelog

Version plan: 0.1 public map live · 0.2 editing moves to Supabase · 0.3 sign-in, applications and claims · 0.4 paid features (contact details for paid members, extra profile links, job board, organisation editing, verified roles), switched on by editors before payments · 0.5 payments (Stripe, tiers, prices) · 0.6 Marketplace, Messages, cards, fans · 0.7 polls · **1.0 (14 Dec 2026): the book as it stands, called 1.0 by D** · 1.x next: organisations ready for B2B, the public launch of membership, events and intros. Small fixes are 1.0.1, 1.0.2 and so on; new features 1.1, 1.2.

## 1.4.2 (24 December 2026)

- The owner's editor-only account shows the book's logo on polls and takes instead of a blank photo (D, 24 Dec). `crosstabs_host.person` returns the app file `/icons/icon-180.png` for the owner; the app reads a photo starting with "/" as its own file. Migration 20261224000001. Service worker cache `dbb-1.4.2`.

## 1.4.1 (24 December 2026)

- People lists (D, 24 Dec): someone with several links to the same entry appears once, with the events folded underneath (e.g. Adam Minoprio on Riptide Racing); on a person, each team or organisation appears once the same way. Mixed roles share the row and each event line names its own. Section counts, signed-out ones included, count people or teams rather than links. People links only; no database change. Service worker cache `dbb-1.4.1`.

## 1.4.0 (22 December 2026)

- QR codes for polls (D, 22 Dec: "Good for people who produce video for non-phone devices"): a QR code for this poll section on every poll page, after the embed section, open to everyone. The code opens the poll in the app (`#poll=<code>`). Downloads drawn in the browser: a see-through overlay tile (720 × 900 PNG), a 16:9 slide (1920 × 1080), a 9:16 portrait card (1080 × 1920) and an SVG. Host options `qr`, `qrUrl`, `siteName` in the crosstabs module; uses the self-hosted qrcode-generator. No database change. Service worker cache `dbb-1.4.0`.

## 1.3.0 (17 December 2026)

- Tiers (D, 17 Dec), poll kind `tier`: put each option in a tier, best first. 2 to 7 tiers, A to F unless renamed (`polls.tiers`). Tap a tier to place the highlighted option, or drag. Options can be left out. Result: the average tier among those who placed it, with the spread. No Other, no right answer.
- `votes.tiers` / `vote_history.tiers` run alongside `picks` (sorted best tier first, so `idx = picks[1]` holds). `ct_create_tier`, `ct_tier_vote`, `ct_tiers_set` (rename any time; change the number only before the first vote). Answers can be added after votes.
- Preview uses the live database, so the setting `preview_kinds` (`crosstabs_host.settings`) hides kinds the live app can't show from every site but preview and sandbox (`crosstabs_host.kind_shown`, by the request's Origin). Emptied when 1.3.0 went live; use it again for the next new kind.
- Service worker cache `dbb-1.3.0`. Migration 20261217000001.

## 1.2.0 (16 December 2026)

- Navigation: five sections (D, 16 Dec): Home, Explore, Polls, Market, You. Phones: a permanent footer (`#tabs`); wider screens: the same five in the top bar. Visitors see Join instead of You. Sections with several pages have a row of buttons in the header (`#subnav`): Home (For you, News, Calendar), Explore (The book, Media), Market (Marketplace, Jobs). Logic: `section`, `SUBS`, `navMark`, `goTab`.
- Home (`#home`, `homePage`): actions due, unread messages, featured polls, news, dates, Marketplace, jobs. Signed-in people land here; visitors still land on the map. Explore has an address (`#explore`).
- After D's first test (16 Dec): the pages of a section are proper tabs; Home opens with bookmarks (moved from You), then the latest featured story, what's on now or the next event, the newest Marketplace post and job, each with a link to the rest; no greeting; the card sits near the end of You; on desktop You is one button at the far right.
- Media is easier to find (D, 16 Dec): All media beside All news on Home, and a Bookmark button on the Media page.
- You (`#account`, the old Dashboard without the news and dates): rows that open on phones. Old links still work.
- Messages: an icon with the unread count in the header. Search on phones shows under Explore. Entries on phones take the whole screen, with See on the map.
- Polls: readable titles in dark mode.
- Two new kinds of poll (D, 16 Dec). **Pick any** (`multi`): more than one answer, as many as they like or up to 2–5 (`polls.max_picks`), with Other; percentages are of voters. **Ranking** (`rank`): put 2 to 20 options in order (tap in order, arrows to adjust); result by average position and how many put each first; no Other. Neither has a right answer.
- A vote stays one row per person: `votes.picks` / `vote_history.picks` hold the chosen answers or the order; `idx` is always `picks[1]`. `ct_ballot` votes on the new kinds (`ct_vote` stays for one answer; both use `crosstabs.cast_vote`). Counts come from `crosstabs.tally`, crosstabs and the teaser from `crosstabs.cut`.
- Edit poll: More than one answer switches a pick-one poll (without a right answer) to pick any, votes kept, and back while nobody has picked more (`ct_multi_set`). Removing an answer takes it out of every vote; a ranking can't get new answers once someone has ranked.
- Crosstabs on the new kinds show a short list per group instead of one stacked bar. Public pages and embeds show both kinds.
- Service worker cache `dbb-1.2.0`. Migration 20261216000001.

## 1.1.0 (14 December 2026)

- Google (D, 13–14 Dec): join as a reader, apply to be listed, or sign in with Google's own button (Google Identity Services, client `769766068263-…`). The `reader` function (action `google`) and the `apply` function (`google`) check the ID token with Google (our client ID, verified email); Google-confirmed emails need no confirm link, so reader accounts are confirmed straight away and applications go straight to the editors. Joining asks for the 18+/privacy tick (an Almost there step if not ticked first). Supabase's own sign-up stays off. No database changes.
- Notifications for editors (D, 14 Dec): web push when an application is waiting (members.status unconfirmed → pending) or a claim is made. Turned on per device from the Editor dashboard (Notifications tile: turn on/off, Send a test, devices). Table `push_subs`; functions `push_subscribe`, `push_unsubscribe` (editors), `push_key_ok`, `push_vapid`, `push_vapid_init`, `push_targets`, `push_result` (service role), `push_send`; triggers `push_application`, `push_claim`; Vault `push_secret`, `push_url`, and the VAPID key pair made by the new `push` Edge Function on first use. Service worker shows the notification and opens the Editor dashboard. Migration 20261214000001.
- Privacy notice: Google sign-in, notifications, Google as a processor.
- preview.darkbluebook.com and sandbox.darkbluebook.com recognised by the app and the functions. Service worker cache `dbb-1.1.0`.

## 1.0.0 (14 December 2026)

D (14 Dec 2026): "I feel we are in 1.0.0 territory now." The version live since 0.7.2 is called 1.0: the public map, editing, applications and readers, profiles and organisations, news, calendar, media, jobs, points, notes and the Dashboard, payments, the Marketplace and Messages, community editors, the member's card, I'm a fan, About you and reader profiles, and Polls, Predictions and Punditry. No feature changes: a What's new entry and service worker cache `dbb-1.0.0`.
- The roadmap's old "1.0: membership network opens publicly" list (member guidelines, privacy and security work, member directory) is now "Before the public launch".

## 0.7.2 (13 December 2026)

- Other: say what (D, 13 Dec): an optional Other answer on pick-one polls (`options.is_other`, kept last); voting Other needs a write-in (2–40, no links, `crosstabs.other_text`), private to the poll's managers and editors (`ct_others`, grouped); Make it an answer (`ct_edit_option` promote) moves everyone who wrote it onto the new answer, with history; Add an Other answer in Edit poll (add_other).
- Takes (D, 13 Dec): one take per voter per poll (2–140, no links, no replies; `crosstabs.takes`), written by paid members and editors (`crosstabs_host.can_take`, the crosstabs switch); likes and reports by anyone signed in (`take_likes`, `take_reports`, `ct_take_act`); hidden after 3 reports (`take_hide_reports`), editors hide or show; 20 new a day; visitors see the top 3 (app and /polls/<code>); poll managers or editors switch takes off (`ct_takes_set`). Privacy notice: Polls section updated.
- An answer typed as "Other" (creating, or Add an answer in Edit poll) becomes the real Other (triggers on `crosstabs.options`, kept last; existing plain "Other" answers converted); Edit poll suggests adding Other; Edit poll button at the top of the poll.
- Service worker cache `dbb-0.7.2`. Migrations 20261213000007–8.

## 0.7.1 (13 December 2026)

- Edit a poll (D, 13 Dec): its managers and editors change the question, note, score labels and answers (rename, add, remove); removing an answer deletes its votes so those voters can vote again, and reopens the poll if it was the right answer; "Edited" shown (`ct_edit_poll`, `ct_edit_option`, `polls.edited_at`; migration 20261213000006).
- Service worker cache `dbb-0.7.1`.

## 0.7.0 (13 December 2026)

Crosstabs: Polls, Predictions and Punditry (D, 12–13 Dec 2026; spec `claude/fans-profiles-crosstabs.md`, feature 2). Built as a separate module so it can be cloned for other sites: site-independent core (schema `crosstabs`, `app/crosstabs/crosstabs.js` + `crosstabs.css`, `Crosstabs.init(host)`) and the book's adapter (schema `crosstabs_host`: who may vote, create, see results and crosstabs, moderate, post as a page and embed; people, pages and the groups polls can be cut by).
- Polls: pick one (2 to 20 answers, an answer can link to an entry) or score (1–5 or 1–10, with end labels). No end date; optional right answer, marked by editors, which closes the poll. Anyone signed in (members and confirmed readers) votes and creates (5 a day). Votes are public to signed-in people, can be changed, and every change is kept and shown. Withdraw by the author.
- Results: overall results public (setting `public_totals`), in the app, on /polls pages and in embeds. Who voted what for signed-in people. Crosstabs (cuts by role, fan groups, nationality, age, gender, home club) for editors and paid members; age and gender are private dimensions, groups under 5 hidden (`min_group`). Featured polls show a teaser cut to everyone.
- Home `#polls` (heading Polls, Predictions and Punditry; nav stays Polls): featured cards, Latest, Most voted, Who called it leaderboard, Recently closed and the archive `#polls-archive`. Poll page `#poll=<code>`; create `#polls-new`. Polls on member entries (bottom, below Fan of), reader pages (right column), organisation entries (polls posted as or shown on them, visitors too) and the Dashboard.
- Organisations: owners and managers post as their organisation, team, club, event etc. (free); all its managers can manage the poll; who posted it is shown to them and editors only. Editors can show any poll on any number of non-person pages (`ct_assign`, table `crosstabs.poll_pages`, migration 20261213000003; the poll keeps its author).
- Embeds (paid members and editors, for polls they manage): Embed this poll gives an iframe plus `/crosstabs/embed.js` (auto height); `/polls/<code>/embed` shows the question and overall result, links back to vote, cached 60 s, frameable by any site. Views and clicks counted by referring site (`embed_hits`, `ct_embed_stats`).
- Any poll can be embedded by any paid member or editor (D, 13 Dec); once on, only editors switch embedding off; view and click counts for the poll's managers and editors. Duplicates: while typing a question, open polls sharing most of its words show as "This may already be a poll" (`ct_similar`, a warning, not a block). Search on the polls page (`ct_list` kind `search`: questions and answers). Duplicate a poll with the same answers. Polls on several pages (`crosstabs.poll_pages`). Up to 20 answers. Migrations 20261213000003–5.
- Public pages from the worker: `/polls` and `/polls/<code>` (own preview card; indexable only with enough votes, `index_min_votes`), in the sitemap.
- Privacy notice: new section Polls. Service worker cache `dbb-0.7.0`; module files versioned with `?v=`.

## 0.6.8 (12 December 2026)

Enhanced profiles and reader profiles (D, 12 Dec 2026; spec `claude/fans-profiles-crosstabs.md`, feature 1). Built on the sandbox.
- About you: optional questions from `profile_questions` (more can be added without app changes): year of birth (year only, 18+) and gender (Male / Female), each with a Private tick, private by default; nationality (members' from their application, read-only; readers pick); home club (pick from the book's clubs or write it in; never creates an entry); first boat you raced on (free text); personal racing highlight (free text, 280). 5 points per answer, once per question ever (`points_rules.profile_answer`, ledger ref `profile:<question>`); members get 5 points for the nationality on their application (backdated). No web addresses, email addresses or HTML in answers (`profile_text_ok`, also checked in the app).
- Profile page (members and readers): no map; title and one progress bar (checklist or photo and bio, plus About you) across the top; profile left, About you right; stacked on phones with a Profile · About you nav. Save shows Saving… and Saved (+points) by the button. Dashboard: About you nudge with points left to earn.
- Members' public answers on their entry under the bio (signed-in readers, members, editors; `profile_answers_of`). Editor dashboard tile: home clubs written in, not in the book (`profile_clubs_missing`).
- Readers: photo (10 points, same reward as members) and bio (500, no links or HTML) (`readers.photo_path`, `readers.bio`, `reader_profile_save`, storage policy "readers add their own photo"); points on their Dashboard. Profile page at `#p=<code>` (`readers.page_code` made on confirmation, `readers.page_on`, `reader_page_code`, `reader_page_set`, `reader_page` for anon and authenticated): photo, name, bio, public answers, Fan of; Copy link, Share, See your page, on/off switch. `fans_of` returns the reader's page code, so their name in an entry's fans links to it.
- Fans list: one row per fan (name, since), no badges.
- Database: migrations 20261212000002_profile_questions.sql, 20261212000003_reader_profile.sql, 20261212000004_reader_page.sql (additive; `fans_of` recreated with an extra column).
- Privacy notice: new section About you (profile questions); If you join as a reader (photo, bio, profile page and link); Points (readers too). Service worker cache `dbb-0.6.8`.
- Sandbox test account reader@example.com (same test password as the others).

## 0.6.7 (12 December 2026)

I'm a fan (D, 12 Dec 2026; spec `claude/fans-profiles-crosstabs.md`, feature 3 of I'm a fan, enhanced profiles and crosstabs, built first because crosstabs needs the fan groups). Built on the sandbox.
- Readers and members tick ♡ I'm a fan on any entry (not their own), up to 500. Always public (D: "If you aren't willing to say you're a fan in public, you're not a fan"). No points.
- Entry, signed in: Fans is a closed group below the link sections and above the Timeline (an entry can have thousands); opening it loads the newest 10 (then +N more) with "since <date>"; members link to their entry, readers are marked Reader. Logged out: "♥ N fans · Join free to see who" near the top.
- A member's entry: Fan of group with their roles. Dashboard: Fan of section (× to drop one); organisation cards show fans and new fans in 30 days to owners and managers. The fuller owner view waits for the organisation dashboard revamp (Medium).
- Database: migration 20261212000001_fans.sql (additive): table `fans`; `fan_set`, `fan_counts` (anon and authenticated), `fans_of`, `fan_of`, `fan_stats` (signed in), helper `fan_ok` (accepted member or confirmed reader).
- Privacy notice: new section Being a fan. Service worker cache `dbb-0.6.7`.

## 0.6.6 (11 December 2026)

The member's card (D, 11 Dec 2026; spec `claude/member-card.md`). A QR code for events, after LinkedIn moved its business card to the phone wallet: the book's version saves the person with a private note about where you met, which LinkedIn's connect doesn't. Built on the sandbox.
- Dashboard: Your card (listed members): QR code for `<app>#card=<invite code>`; Show full screen (white, screen kept awake), Download (1080 × 1350 PNG), Share (sends the picture with the link where the phone can share files, e.g. straight to Google Wallet; otherwise the link) or Copy link, See your card. The code is kept on the device so the card shows offline. QR drawn in the browser with qrcode-generator 1.4.4 (MIT, Kazuhiko Arase), self-hosted at `/vendor/qrcode.js` and saved by the service worker (cache `dbb-0.6.6`).
- Card page `#card=<code>`: photo, name, Founding badge, current roles and bio; the map centres on the person. One action: save (bookmark) and add a note, filled in with "Met at <event>, <date>." when the member marked I will be attending on an event that's on today (a day either side), otherwise "Met on <date>.". Signed in with notes: saved at once and the entry opens. Signed out: the note, then Join free as a reader on the same page, or Sign in. The scan stores the invite code like `?ref=`, so a scanner who applies is tied to the member.
- Notes from the card page before an account: sent with the reader sign-up (`reader` Edge Function, `card` field) and held in `card_holds` for brand-new reader sign-ups only; kept on the device too. Once signed in (any device), `card_claim` turns held notes into a note and a bookmark; the device copy is saved through the normal offline notes path (same note id, so no duplicates). The confirm email says the person will be waiting in their bookmarks.
- Database: migration 20261211000002_member_card.sql (additive): `card_view(code)` (anon and authenticated; current curated roles, not the Listed in placeholder; today's attended event), `card_holds` (no client access; cascades with the reader sign-up), `card_hold` (service role), `card_claim()` (readers and members).
- Later (D, 11 Dec 2026): Apple and Google Wallet passes.
- Fix: on phones the account menu (your name) opened off the left of the screen since the shorter header (0.6.4); it now opens rightwards from your name.

## 0.6.5 (11 December 2026)

Feedback and error reports for signed-in accounts only (D, 11 Dec 2026), so the editors' queue can't be spammed.
- Database: migration 20261211000001_reports_signed_in.sql: insert policy "signed-in accounts send a report" (authenticated, own `user_id`) replaces "anyone sends a report"; insert revoked from anon. `reports_guard` sets the account's own email (from `auth.users`) and `user_id`, and refuses more than 10 feedback or error reports an hour per account (the 60 an hour overall stays). `msg_report` unaffected. Sandbox first; live at ship, after the app.
- App: signed-out visitors get Join free / Sign in / email the editors instead of the form; signed-in, the email field shows the sign-in email, read-only.
- Privacy notice: Reports and feedback, and the line pointing people in the book to Report an error, say an account is needed (or email the editors).

## 0.6.4 (11 December 2026)

Marketplace posts for paid members; shorter phone header (D, 10 Dec 2026). Built on preview.
- Marketplace in the top bar and menu for everyone. Non-paid visitors get the top of the page: free members "Become a paid member to see the posts" (to the Dashboard), readers "Apply to be listed", logged out Join and Sign in; counts by category for those signed in (`offers_counts`).
- Entries: non-paid visitors see "Marketplace: N offering · N looking for" instead of the posts, like event attendance (also on the logged-out entry view). Dashboard Marketplace section for free members reworded.
- Database: migration 20261210000002_offer_entry_counts.sql: `offers_entry_counts()` (per entry and side, anon and authenticated; a person's posts count on their own entry; ended roles excluded). Applied to live before preview. Migration 20261210000003_offers_paid_read.sql: `role_offers` read policy "paid members, editors and the poster read offers" (`is_paid_member()` or `is_editor()` or own rows), replacing "members and editors read offers". Sandbox 10 Dec; live at ship, after the app.
- Phone header (D, 10 Dec 2026): smaller title (20px, no tagline or version) with the menu button always top right; Join, Sign in and search on the second row ("Search the book" placeholder on phones); Filters moved onto the map, top left, still opening the filters in the header.
- Privacy notice: Marketplace section says who sees posts (paid members, editors, the poster) and that everyone else sees counts; headline and description.

## 0.6.3 (10 December 2026)

Marketplace layout and headlines (D, 10 Dec 2026). Built on preview.
- Migration 20261210000001_offer_headline.sql (additive; applied to live before preview): `role_offers.headline` (up to 80); `detail` (now the description) up to 500. New 9-argument `offer_save` and `entity_offer_save` with a required `p_headline` (placed before the defaulted arguments, so calls are never ambiguous with the 8-argument versions, which stay for the app before 0.6.3). `offer_headline_ok` (3 to 80 characters, no links). `offer_check`: description up to 500; the "Other needs a line" rule dropped (the headline covers it). `msg_start` stores the headline in the conversation's `about`.
- App: Headline (required) and Description (optional, textarea) on the form. Posts lead with the headline in dark blue (`--head`; lighter in dark mode), then who and the role, the description, place, event and date, and the category at the foot; posts without a headline show their category instead. Same order in the Offering and Looking for sections on entries; the Dashboard shows side, headline and category; conversations show "About: side: headline". Search covers headlines. All view: a green Offering or amber Looking for label before the headline and a matching left stripe (`--k-offer`, `--k-seek`, with dark-mode shades). Contact about this sits under the post on all widths (it squeezed the post on phones).

## 0.6.2 (9 December 2026)

- Marketplace categories (D, 9 Dec 2026): "Sponsorship" renamed "Sponsors and partners" (key `sponsorship` unchanged); "Sponsor introductions" (`sponsor_intros`) removed from the list. No statements used it; the database still accepts the key. App only.
- Marketplace page: an All tab (first, before Offering and Looking for) shows both together, each row marked Offering or Looking for (D, 9 Dec 2026). All is the default when the page opens.

## 0.6.1 (9 December 2026)

Community editors (D, 9 Dec 2026). Spec: claude.ai project doc `claude/community-editors.md`. Built on preview; the database change is tested on the sandbox and is additive.
- Database (migration 20261209000010): table `community_editors` (no direct writes). Functions `is_community_editor`, `ce_locked_ids` (members' own entries and claimed organisations), `ce_update_entity` (name, note, country, sectors, media tags, event dates; not kind, level or id), `ce_save_link` (add or edit a link between existing curated entries; neither end owned or managed; not member-added links; blank source becomes "Community editor"; origin stays editorial), `set_community_editor` (owner only; accepted members who aren't editors; gives 12 months' free paid access unless they already have it; removing keeps the free access to its end date), `community_editor_board` (editors: entries and links touched, each counted once, from the audit log). 300 changes a day brake. Community editors are not editors: no Editor dashboard, no deletes, no new entries.
- App: Make community editor / Remove community editor on a member's entry (owner, beside Make editor); community editor tools on entries (Edit this entry where allowed, New link) and Edit on allowed links; entry form without kind, level or delete; link form without delete, source optional; Editor dashboard tile "Community editors: entries and links touched"; "Community editor" in Dashboard and Account status.
- Same day (D): no free access for members who already pay (Founding, or yearly active); C Seaton Bond's pointless free access removed (migration 20261209000011). Public "Community editor" badge on profiles (`community_editor_badges`, readable by everyone) and a line on the Dashboard's Membership tile. Edge Function `notify` kind `community_editor`: emailed when made a community editor (owner only), with Send the email again on their entry.
- Same day (D): community editors' searches aren't logged, so they stay out of the editors' search report (like editors').

## 0.6.0 (9 December 2026)

The Marketplace (offering and looking for) and Messages (D, 9 Dec 2026; roadmap: Small). Spec: claude.ai project doc `claude/offers-messages.md`. Built and tested on the sandbox; database changes applied to live before preview (all additive).
- Database: table `role_offers` (a statement on a member's role link or on an entity's own; kind offer or seek; 12 categories; line up to 160; optional country, place, event). Functions `offer_save` (own current roles; paid members and editors), `entity_offer_save` (owners and managers via `can_edit_org`, paid; editors), `offer_remove`, `offer_check`, `offers_counts` (readers' teaser). Read: accepted members and editors. Messages: tables `msg_threads` (per statement and sender; read, alerted and deleted times for each side), `msg_messages`, `msg_blocks`, no direct access; functions `msg_start` (paid members and editors; 5 new a day), `msg_send`, `msg_list`, `msg_unread`, `msg_thread`, `msg_block`, `msg_report` (into reports as feedback, with the other side's latest three visible messages), `msg_delete` (for the caller; erased when both have deleted), `msg_purge` (daily job `msg-purge`: no new message for 24 months), `msg_alerts_set` and `members.msg_alerts` (opt-in, off by default), `msg_heavy` (editors: 100+ started in 30 days), `msg_alert_take` (service role). Sandbox migrations 20261209000003 to 20261209000009.
- Edge Function `notify`: kind `message`, a no-content alert when due (opt-in; one per conversation until read; at most every 6 hours).
- App: Marketplace page `#marketplace` (top bar and menu; old `#offering-looking-for` still opens it) with Offering and Looking for tabs, category and country filters and search; Offering and Looking for sections above the roles on entries (a person's only on their own entry; an entity's own with Add and Edit for its managers and editors); Dashboard sections Marketplace and Messages; Messages page `#messages` and conversations with reply, block, report and delete, no map; Contact about this; Account page: Email me when I get a new message. Editor dashboard: Heavy messaging tile and banner. Dashboard: Your events under Coming up. Long Marketplace and Messages lists aren't cut at 15.
- Privacy notice: new sections Marketplace and Messages.
- Sandbox refresh (same day): links now come through live's key-checked `sandbox_links_export` (migration 20261209000002), since anonymous visitors can't read link roles, notes or sources.

## 0.5.8 (9 December 2026)

- /news, /news/YYYY-MM, /news.xml and /sitemap.xml are cached for 2 minutes instead of 10 (D, 9 Dec 2026: a story he'd just added didn't show on /news). /jobs keeps 10 minutes. Worker only; no app or database change.

## 0.5.7 (9 December 2026)

News tidy-up and the editor's take (D, 9 Dec 2026). Built on preview.
- Migration 20261209000001_story_takes.sql (additive): `stories.take` (up to 280 characters) and `stories.take_by` (the signature, e.g. "Dave, Editor"); a 7-argument `save_story` with `p_take` and `p_take_by`. The 5-argument `save_story` stays until the next clean-up, so the app before 0.5.7 keeps working.
- App: Editor's take and Signed on the story form (signature remembered on the device, else the editor's first name + ", Editor"). The take shows in italics under the headline on All news, In the news and entries' News. All news is grouped by week (Monday to Sunday) under a shaded week bar, the latest 4 weeks with Show earlier weeks, and a search over headline, take, source and tagged names. (Filter chips for Editor's picks and the most-tagged entries were tried on preview and dropped, D 9 Dec 2026: they'd look strange as the names change.) On desktop, business news on the left and From the media in a right-hand column; stacked on phones as before. Editors: Copy this week beside each week copies the stories as plain text for the Monday LinkedIn post. Loads without the take columns if they're missing.
- News page uses the full width with no map, like the Media page (D, 9 Dec 2026: names open the entry on the map anyway and headlines leave the book). The take sits on its own row (`grid-column: 1/-1`); it had landed in the narrow right-hand column.
- Dashboard: In the news removed (D, 9 Dec 2026: people have many news sources, and News is in the main nav). Coming up stays in the left column; the overview keeps In the news.
- Media page: the featured title's stories (Yacht Business) fill the box's width (`auto-fit` instead of `auto-fill`, which left empty columns on the right on wide screens).
- Worker: /news shows the latest 4 weeks of stories by week with takes, plus an archive of months; /news/YYYY-MM is one month (404 for a month with none); /news.xml puts the take first in each description; /sitemap.xml is now built by the worker and lists the month pages. `_routes.json` adds /news/* and /sitemap.xml.

## 0.5.6 (7 December 2026)

- Signed-in visitors no longer see the signed-out view while the account check runs (D, 7 Dec 2026). With a saved copy of the book, the first render happened before `checkAuth()` answered (two network round trips), and `checkAuth()`/`loadMe()` also cleared `canEdit` and `ME` before fetching. Now: after each check the visitor's own member or reader record and editor flag are kept in localStorage (`dbb-me`, only if the token's user matches), restored at the start of `start()` before the first render, refreshed by the check, and removed on sign-out (`saveAuth(null)`) or when the session is invalid. `checkAuth()` and `loadMe()` keep the current values until the answers arrive. No database change.
- Privacy notice: Signing in, and your browser now says the browser keeps the visitor's own record while signed in.

## 0.5.5 (7 December 2026)

Event attendance (D, 7 Dec 2026). Spec: claude.ai project doc `claude/event-attendance.md`. Built and tested on the sandbox; migration applied to live before preview (additive).
- Migration 20261207000001_event_attendance.sql: table `event_attendance` (user, event, optional `link_id` to the member's own role link, `capacity` text, `shared`, timestamps; key user + event; members read only their own rows). Functions: `is_paid_member`, `attendance_event_ok` (editions, rounds and one-off events, not series or anything with rounds), `attendance_set` (paid members only), `attendance_remove`, `attendance_who` (an event's shared list, newest first; paid members and editors), `attendance_of` (a member's shared attendance for their profile; paid members and editors), `attendance_counts` (everyone, shared only). Tested as each role on the sandbox.
- App: on events, paid members choose I will be attending / I was there (worked out from the dates), capacity (As a fan by default, one of their current roles, or a new role at a team, club, organisation or event, which can be added to their profile through `member_add_role`), and Show my attendance to paid members (off by default). Paid members and editors see who's going (latest 5, +N more, search); free members see the count with Become a paid member; logged out, the count with "Paid feature: join to see more". "Will be attending" under a member's roles on their profile. Dashboard: Your events tile (upcoming and log-book), or a prompt for free members. Share card: a 1080×1350 picture drawn in the browser to download or share.
- Privacy notice: new section, Events you're attending.
- Dashboard in the main nav (and the phone menu), before Calendar, for signed-in members and readers (D, 7 Dec 2026): the logo also goes there, but that wasn't obvious.
- Free paid access lasts 12 months (D, 7 Dec 2026), like a yearly subscription, not for life. Migration 20261207000002_comp_until.sql: `members.comp_until` (set to 12 months from the day an editor gives it; free access already given runs 12 months from 7 Dec 2026); `sync_member_tier` counts it only until then; daily job `comp-expire` (`comp_expire()`) switches it off afterwards (comp false, date kept). What else happens at the end is to be decided. App: the editor's line on a member's entry shows the end date (or when it ended) and the button reads Give free access for 12 months; the member's Account page and Dashboard Membership say until when.

## 0.5.4 (6 December 2026)

- Account page (D, 6 Dec 2026: the signed-in email was hard to find). Person menu: the header shows name, then the sign-in email; new item Account between Your profile and Sign out. The page (`#my-account`, mode `myacct`; the Dashboard keeps `#account`) shows Signed in with (email), Account (Editor / Member / Reader / application state), Member or Reader since, and for members Membership (Founding since, yearly renews or cancelled, paid by an editor, or free). Buttons: Manage subscription (yearly), Become a paid member or Membership options (to the Dashboard), Your profile or Your reader account, Sign out. Changing the sign-in email is by feedback to the editors for now. No database change.

## 0.5.3 (6 December 2026)

- Menu (D, 6 Dec 2026): What’s new, Send feedback and Privacy moved out of the menu into a small footer at its foot (links row, then © line), on phones and desktop. The menu now holds the sections (phones), Install app and Contact us.
- The menu's version number was stuck at v0.3.45. It and the one by the title are now set from the newest What's new entry (`UPDATES[0].v`), so they can't fall behind; the HTML carries the current number as a fallback.

## 0.5.2 (6 December 2026)

- Editor dashboard: New reader sign-ups card, next to Applications waiting (D, 6 Dec 2026). Reads `readers` (editors read all rows under its existing policy), newest first, up to 500: name, reader or not confirmed yet, news tick, email, sign-up date. The count is sign-ups in the last 7 days; the footer gives readers in all and how many want news. No database change.
- Dashboard Membership offers: name and price, description and button now stack, instead of the button squeezing into a narrow second column on desktop (D, 6 Dec 2026).
- Founding offer on the Dashboard now reads "Support The Dark Blue Book. One-off payment, membership for life." (D, 6 Dec 2026), replacing "No renewals. Only until The Dark Blue Book opens publicly."
- Founding no longer closes at 1.0 (D, 6 Dec 2026: the book is already public; Founding stays on sale until a higher tier, e.g. Platinum or Pro, exists). Join page and the 0.5.0 release note no longer give a closing date; Stripe product descriptions updated.

## 0.5.1 (6 December 2026)

Contact details for paid members (D, 6 Dec 2026), 0.4's first paid feature.
- Migration 20261206000003_member_contacts.sql (applied to sandbox and live before the app; additive): `member_contacts()` returns each listed member's contact email and phone, each only if they ticked show to paid members, and only to callers who are paid members (tier paid: paying or free access) or editors; anyone else gets no rows, anonymous visitors can't call it. `public_profiles()` gains a last column `has_contact` (yes/no only). Tested on the sandbox: a free member gets 0 rows, a paid member gets them.
- App: on a member's profile, paid members and editors see Contact: the email (mailto) and the number as a WhatsApp link (wa.me, digits only). Free members see "Contact details are shown to paid members" with Become a paid member; readers the same line without the button; the member sees "Your contact details are shown to paid members". Profile toggles now say shown to paid members only. Contacts load again after paying.
- Still to do from 0.4: member guidelines page (planned to come first; D chose to switch contacts on now).

## 0.5.0 (6 December 2026)

Shipped live 6 Dec 2026. Payments (D, 5–6 Dec 2026). Built on the sandbox (Stripe test mode, dbb-sandbox, `sandbox` branch) and tested end to end by D: yearly purchase, upgrade from yearly to Founding. Database and functions on live 6 Dec 2026; tested on preview against live by D (Founding with a promotion code, 6 Dec 2026). Checkout allows promotion codes; a 100% code (no payment required) still makes a Founding member.
- Products (Stripe account Antipodeon, Managed Payments, tax code txcd_10701400): The Dark Blue Book Membership, USD 49.99 a year; The Dark Blue Book Founding Member, USD 199 once, no renewals, open until 1.0, no cap (D, 5 Dec 2026); upgrade price USD 149.01 for yearly members, so everyone pays 199 in total (D, 6 Dec 2026). Called Founding member, not lifetime.
- Migration 20261206000001_billing.sql: `members.comp` (paid access given by an editor; the members already switched on keep it as comp); table `billing` (one row per member: Stripe customer, plan yearly or founding, status, subscription, renewal date, cancel at period end, Founding paid date; RLS own row, editors read all; written only by the webhook); table `stripe_events` (events already handled); `sync_member_tier` (paid when comp, Founding paid, or yearly active, trialing or past_due); `set_member_tier` now sets comp; `billing_record` (service role; idempotent; a Founding member stays Founding whatever yearly events arrive later).
- Migration 20261206000002_founding_badge.sql: `public_profiles()` gains a last column `founding`.
- Edge Function `checkout` (no JWT check, signs the caller in itself): `checkout` opens Stripe Checkout with Managed Payments for an accepted member (subscription mode for yearly, payment mode for Founding; the upgrade price when the member is on yearly); `portal` opens Stripe's customer portal. Price IDs are built in per project (sandbox test, live live). Secret STRIPE_SECRET_KEY (restricted key).
- Edge Function `stripe-webhook` (no JWT check; Stripe signature checked against STRIPE_WEBHOOK_SECRET, 5-minute tolerance): checkout.session.completed, customer.subscription.created/updated/deleted (reads the subscription as it is now), charge.refunded (a full refund switches Founding off). Founding paid while on yearly cancels the yearly subscription at once. Stripe endpoints: test we_1UjGlo9VLFa69uLRJ815avaI, live we_1UjaU79VLFa69uLRi1fftehc.
- App: Membership section first on the Dashboard (both offers; yearly members see renewal, Manage subscription and the USD 149.01 upgrade; Founding members a thank-you; readers don't see it). Coming back from Stripe (?paid=) waits for the webhook, up to a minute. Founding members' profile badge reads Founding member since <month>, in gold. Editors see on a member's entry whether they pay, and Give free access / Remove free access. Join chooser: Paid member card no longer says coming soon.
- Sandbox: also has the 0.3.58 invitation and 0.3.59 reader migrations now; sandbox branch merged with main 0.3.59.

## 0.3.59 (5 December 2026)

Shipped live 5 Dec 2026. Join offers a choice: Reader, Member, Paid member (D, 5 Dec 2026). Built straight on preview (sends email), every database change additive or widening.
- Readers: an account with access but no place on the map (no entry, profile or roles), with no editor step (D, 5 Dec 2026). Sign-up is name, email, optional news tick box and the 18+/privacy tick box. Confirming the email makes you a reader and signs you in.
- Migration 20261205000001_readers.sql (applied to live before review): table `readers` (unconfirmed, reader; RLS: own row, editors read all) and `reader_tokens` (hashed, single use, 7 days); `is_reader()`; `reader_signup` (service role; deletes unconfirmed sign-ups after 7 days; 60 an hour flood brake), `reader_token_new`, `reader_confirm_token` (service role), `reader_confirm_self` (signing in with an ordinary link confirms too), `reader_update`, `reader_delete` (the sign-in account goes too unless it also holds an application or is an editor). `can_see_jobs` and `job_track` include readers; `job_events.user_id` now references auth.users; `job_applicants` gains a last column `who` (member or reader), so the live app is unaffected. Notes and bookmarks write policies allow readers.
- Edge Function `reader` (new, version 1, no JWT check like apply): `signup` creates or reuses the sign-in account and emails app#reader=<token> through Resend (falls back to a one-hour sign-in link); members and applicants get a sign-in link instead. `confirm` uses the token, generates a one-time magic-link token for the email and verifies it, and returns the session to the app.
- App: Join (top bar, job teasers, Sign in) opens the chooser at #join: Reader (Join as a reader), Member (Apply to join, unchanged), Paid member (coming soon: USD 49.99 a year or Founding member USD 199, apply as a member first). Readers' home is the Dashboard without the member parts (profile, organisations, points, invite): header with Apply to be listed and Jobs, Actions, Bookmarks, Notes, In the news, Coming up. Reader account page: name, news choice, delete account. Readers see full job ads; under Apply now they're told the hirer sees their name marked as a reader, with Apply to be listed. Hirers' Apply list marks each person Member or Reader (not listed in the book); view counts say people, not members. A signed-in reader's application is prefilled with their name and email.
- Privacy notice: new section, If you join as a reader; Job ads and notes sections mention readers.
- Public view of entries (D, 5 Dec 2026): anyone not signed in as a reader, member, applicant or editor sees the map, and on an entry only the title (kind, sectors, country, event dates), the bio (entry note; member photo and bio; organisation logo and About) and the number of links per category plus Past, with Join free and Sign in. Hidden from them: who each link is with, roles, notes, sources, past roles, news, About notes, Latest piece, jobs, organisation website, socials and contact, the timeline and the notes box. Map line tooltips show only the two names. Signing in or out refreshes both.
- The News page (#yacht-racing-news, /news) and the Media page stay fully public (D, 5 Dec 2026); only the news list on an entry is hidden from logged-out visitors.
- Links are now loaded with the visitor's sign-in: signed in, all columns with their token; logged out, without role, note and source. Signing in without a page load (reader confirm link, sandbox password) reloads them. Token refreshes are shared, so the book and the sign-in check can't both spend the refresh token.
- Migration 20261205000002_links_public_columns.sql, applied to live right after this release went live (5 Dec 2026) (the live 0.3.58 app reads role, note and source anonymously). It takes table SELECT on links from anon and grants only id, from_id, to_id, cat, context_id, start_date, end_date, created_at, origin, status. Tested on live inside a rolled-back block: anonymous visitors still see all 2,121 curated links, and role is refused.
- The sandbox database has no readers table.

## 0.3.58 (2 December 2026)

- Editors get an Editor dashboard button at the top of their (member) Dashboard. Since 0.3.54 the Dashboard is home, so on phones the overview's editor tools row was no longer where you land, and the Editor dashboard was only in the ☰ menu (D, 2 Dec 2026).

## 0.3.57 (2 December 2026)

Editors invite people to manage an organisation, with the role granted outright (D, 2 Dec 2026). Built straight on preview.
- Migration 20261202000004_editor_org_invites.sql (applied to live before review): `org_email_invites.grant_role` (owner or manager). `invite_manager_any` gains `p_role` (only honoured for editors): a member gets the role at once (no Accept step) and any pending invitation is cleared; anyone else's emailed invitation carries the role. Editors may send 50 invitations a day (owners 10). `take_email_invites` now returns `{invites, roles}`: roles from editors' invitations are granted on the member's first sign-in after acceptance. `org_email_invites_for` and `email_invites_for_applicant` include the role. (Replaces two functions added earlier the same day, which only preview called.)
- Edge Function `notify` version 4: `invite_any` takes `role`. Member: "You can now manage …" with a link to the organisation. Non-member: "Manage … on The Dark Blue Book" with a link to the organisation in the book and the apply link; says they'll have the role straight away once accepted, nothing to claim; lasts 7 days.
- People page: the editors' role switch reads "Change to manager/owner" (was "Make manager" beside an Owner, which looked like both roles).
- App: Invite to manage on the Editor dashboard (owner account only): email, organisation (organisations only), Manager or Owner. The organisation's people page gives editors the same choice (or "Ask them to accept"). Pending invitations show the role. On first sign-in after an editor's invitation turns into a role, the member lands on the organisation. Editors reviewing an application see "becomes a manager when you accept".

## 0.3.56 (2 December 2026)

Invite anyone to manage an organisation (D, 2 Dec 2026). Built straight on preview (the sandbox can't send email), with every change additive.
- Migration 20261202000003_org_email_invites.sql (applied to live before review): new table `org_email_invites` (entity, email, invited_by, 7-day expiry, first set at 30 and shortened the same day by D; RLS on, no policies, read and written only through functions) and functions `invite_manager_any` (service role only: an accepted member's email gets the normal invitation via `invite_manager`; any other email is stored, one per organisation and address, and the inviter's invite code returned), `take_email_invites` (a signed-in member's emailed invitations become normal `org_invites`), `org_email_invites_for` and `cancel_email_invite` (owners and editors), `email_invites_for_applicant` (editors). Same daily limit of 10 invitations per inviter, now counting both kinds. `org_invites`, `invite_manager` and the accept step are unchanged.
- Edge Function `notify` version 2: new kind `invite_any`. Members get the invitation email pointing to their Dashboard; anyone else gets an email asking them to apply, with the inviter's invite link (?ref=…#apply, so the inviter gets referral points when they're accepted). The email says the invitation lasts 7 days. The kinds `invite` and `claim_approved` are unchanged (version 1 is the rollback).
- App: Invite a manager takes any email ("Invitation sent to …"); pending emailed invitations show under Invited with their lapse date and Cancel. On sign-in, accepted members' emailed invitations turn into normal ones (Dashboard: Accept or Decline). Editors reviewing an application see "Invited to manage … by …".
- Privacy notice: new section, Invitations to manage an organisation.

## 0.3.55 (2 December 2026)

- Dashboard, members with no organisation: Find your organisation used to put the cursor in the top search bar, which was easy to miss, so the button seemed to do nothing. It now opens a search box under the button that lists matching organisations as you type (up to 8, names starting with the text first), each with Claim (opens the claim form) and a link to the entry. Nothing found: a line on adding it as a role first. The prompt now says "organisation" (only organisations can be claimed). Straight to preview (D, 2 Dec 2026).

## 0.3.54 (2 December 2026)

The Dashboard: home for signed-in members (D, 2 Dec 2026; built on the sandbox, reviewed on preview; design in the project doc claude/member-dashboard.md).
- New page at #account for accepted members: header (photo, name, Member/Paid/Editor, points, profile progress with Finish your profile, Edit your profile, See yourself on the map) and tiles in the editor dashboard's style: Actions due (open actions, overdue first, then by due date; 5 shown; Done tick inline; Add a note; All notes and actions), Bookmarks (the same anchors as on My notes), Recent notes (3), Your organisations (owners and managers: roles, invites and claims, plus live job ads, views, Apply clicks and ads ending within 7 days), Points (kept small: balance, Show history, photo hint; D, 2 Dec 2026) and Invite people (link, copy/share, joined · waiting · points).
- Section nav under the header (Actions, Bookmarks, Notes, Organisations, Points, Invite; only the sections shown), sticky at the top of the panel while scrolling (wraps to two rows on phones; flex:none so the panel's column layout can't squash it under the tiles); each button jumps to its tile. Your organisations comes before Points (D, 2 Dec 2026).
- Home for signed-in members: the overview's In the news and Coming up (same functions) sit on the page too; Featured is left out (it's for new visitors; D, 2 Dec 2026). Desktop: those on the left (a third), the member's tiles on the right in newspaper-style columns (CSS columns, so a long Actions tile doesn't leave gaps beside shorter tiles; one column when the space is under about 680px); phones: one column, Actions due first, then the book's cards, then the rest. The section nav leaves them out (News and Calendar are in the main nav).
- Your organisations moves out of the tiles to the top, beside the member block on desktop (under it on phones): a card per organisation with logo, role, live job ads, views, Apply clicks and ads ending within 7 days, and Open / Post a job (if allowed) / Managers (owners); invitations (Accept, Decline) and claims sent show there too. Members with none see a prompt to claim theirs (Find your organisation focuses search). Organisations leaves the section nav (D, 2 Dec 2026).
- Called **Dashboard** in the menu (with the count of actions due); The Dark Blue Book at the top left opens it for signed-in members. My notes is folded in: the menu item and page are gone, #my-notes opens the Dashboard, and the Actions and Notes tiles carry everything (Show all, Done). The editors' Dashboard is renamed Editor dashboard (top bar, menu, page heading) (D, 2 Dec 2026).
- Account menu: Dashboard first; the Points and Invite people items are gone. #invite and the old Points links open #account. Applicants and editors without a membership still get the old account page.
- Profile: the points line, invite call-out and Points section are removed; a line and a button point to Your account.
- Signing in from the overview lands on Your account (before: only when the profile checklist wasn't done).
- No database change. Bookmarks stay anchors, not a follow feature; no "since your last visit".
- Sandbox test data: Test Member (member@example.com) given 4 bookmarks and 5 notes (3 actions, one overdue).

## 0.3.53 (2 December 2026)

- Saving an entry or link could leave the editor stuck on the form, though the save had gone through: after saving, the app fetches the whole book again, and if that fetch failed or timed out (a weak connection) the error was swallowed and nothing was redrawn. The same had happened with Dr. Mark Bawden on 17 Nov. Now the panel is always redrawn: the saved entry opens, or, if the refresh failed, the overview says the save went through and to reload in a moment. Refresh failures are also logged to the browser console. Editors only (What's new).
- The id boxes' pattern `[a-z0-9-]+` is invalid under the `v` flag browsers now use for pattern attributes (logged as an error, check skipped); it is now `[a-z0-9\-]+`.

## Feeds function: YouTube channel pages (2 December 2026, no app change)

- Adding Bow Caddy Media's YouTube channel (youtube.com/@crosbielorimer3918) failed with "error sending request": the server couldn't reach the channel page. A /channel/UC... address now gives the feed without reading any page; a handle page (/@name, /c/, /user/) gets one retry, then the mobile site, and its channel id is read from the feed link or the page data. If the long-form uploads list (no Shorts) is missing or empty, the full channel feed is used, still skipping #shorts. Any dropped connection gets one more try. Edge Function `feeds` redeployed (version 9).

## 0.3.52 (2 December 2026)

Media on the map (D, 2 Dec 2026).
- The Media cohort (group entry `media`) is drawn as a node under Everything and the Media lens, with spokes worked out in the app (never stored) to every org and person in the media sector (32 at release, including The Dark Blue Book). Faint dotted lines (class lk virt); the node is media-coloured with a dark ring and always labelled; selecting it opens the Media page as before.
- The spokes aren't links in the book: the editors' Not linked to the map card and the Listed in tidy ignore them, so media outlets with no real relationships stay on the to-do list.
- Media lens leaves out "Listed in" placeholders: The Dark Blue Book is in the media sector, so every placeholder had counted as a media link (e.g. Matteo de Nora showing under Media).

## 0.3.51 (2 December 2026)

Orphans and the map (D, 2 Dec 2026).
- Data, straight to live: the 64 entries not connected to the main map (34 with no links; 30 people in small cut-off groups, e.g. Jamie Boag and B&G Sports) linked to The Dark Blue Book as "Listed in" (source Editor, note "Placeholder until the entry has real links"; l1967–l2030). The internal Media group left out.
- Migration 20261202000002_listed_in_tidy.sql (applied to live): after any link is added or changed, "Listed in" placeholders whose entry is now reachable from The Dark Blue Book through real links are deleted (the audit log keeps them). Remove-only. Tested on the sandbox; confirmed on live by D (Swiss Sailing Team, Ronstan).
- Editor dashboard: Entries with no links becomes Not linked to the map (only Listed in, or cut off): entries not reachable from The Dark Blue Book without placeholders (90 at release). Editors-only What's new entry.

## 0.3.50 (2 December 2026)

Bookmarks (D, 2 Dec 2026): personal shortcuts, so members don't have to search for the same entry every time.
- ☆ Bookmark under the name on every entry, for accepted members (★ Bookmarked when on; click again to remove).
- Bookmarks section at the top of My notes (#my-notes), A to Z, one click to open the entry, × to remove. Moves to the member dashboard when that's built.
- Private to the member, editors included. Offline first like notes: kept on the device (the notes IndexedDB, version 2, store bookmarks) and sent on the same triggers; signing out sends what's waiting, warns if it can't, then clears the device.
- Migration 20261202000001_bookmarks.sql: bookmarks (one row per member and entry; upserts on it; removing sets deleted_at; the latest change wins by updated_at; user and created date can't change; 1,000 per member). Readable and writable by the member only; writing needs an accepted member (is_member()). Deleted with the account or the entry. Removed bookmarks purged after 90 days (pg_cron bookmarks-purge, monthly). Tested on the sandbox as member, editor, signed-in non-member and visitor; applied to live before preview.
- Privacy notice: new section, Your notes and bookmarks (also covers notes, which hadn't had one).

## Media list trimmed (2 December 2026, straight to live)

- Latest from the media shows the newest 10 pieces in all (was up to 60, 15 before Show more), still at most 3 a title (D, 2 Dec 2026: each title's card below has its own). The filter still searches every piece held.

## Feeds function fix (2 December 2026, no app change)

- Podcast feeds hosted on Transistor (and any host that links episodes to its own pages) came back empty: the same-site check meant for Sailing Anarchy's feed dropped every item whose link wasn't on the channel's site, and Transistor links episodes to share.transistor.fm while the channel links to the show's site (Sailfaster: sailfaster.com). Items with an audio or video enclosure are now always kept as the feed's own. Edge Function `feeds` redeployed (version 8).

## 0.3.49 (2 December 2026)

Notes and actions (spec agreed with D 30 Nov 2026: claude/notes-feature.md in the project).
- Private notes for accepted members: optional heading, text, "Action required" with an optional due date, and Done. + Note floats at the bottom right on browsing pages (hidden while a form is open). A note made with an entry or a job ad open is attached to it ("Attached to …" in the form, with Detach; not "About", which is the editors' section); job ads also get an Add a note button beside Apply now.
- Your notes show on the entry they're attached to, for the author only, and nothing shows when there are none. My notes (account menu, #my-notes): All (everything not done, overdue actions first, then newest; D, 2 Dec 2026), with filters Actions (by due date), Notes and Done; tick actions done in place; a count of actions due today or overdue beside My notes in the menu.
- Offline: notes live on the device (IndexedDB, one store per account) and are sent when there's a connection (on load, when the page comes back into view, and when the connection returns); each shows "Not synced yet" until then. Works offline even after the sign-in has expired (the account is read from the saved token; only for an account that was confirmed as a member on this device). Signing out sends what's waiting, warns if some can't be sent, then clears the device.
- Migration 20261201000002_notes.sql: notes (id made on the device; upserts on id; the database keeps the newest edit by updated_at, a deletion always wins and empties the note, user and created date can't change; 5,000 notes per member). Readable and writable by the author only; writing needs an accepted member (is_member()). Editors can't read them. Deleted with the account. Deleted notes' tombstones purged after 90 days (pg_cron notes-purge, monthly). Tested on the sandbox as member, editor, signed-in non-member and visitor.
- Sandbox brought up to date with live first: media feeds and About tables (they had gone straight to live).

## 0.3.48 (1 December 2026)

Editors' About section (D's brief, 1 Dec 2026): short, dated knowledge snippets on any entry, from news, events and conversations, without writing an article or editing old ones.
- About section on every entry (after the person's profile, or the organisation's profile), shown when it has entries; editors always see it with Add to About. Separate from the Note (unchanged), the organisation profile's About text, news stories (not linked) and members' private notes. One entity per entry: a fact about two entities goes in the link's note (the form says so).
- Each entry: text (required, up to 1,000 characters), date of the event or fact (optional), source (optional: a link, shown as a link with nofollow, or free text such as "Told to the editor, WYRF Amsterdam, Nov 2026"), date added and added by (set by the database, shown to readers), edited date.
- Editors edit and delete in place. Delete offers Delete (the log keeps what it said) or Delete and redact (wrong, unfair or legal: the public log shows only "Entry removed, <date>"; editors still see the text).
- Change log: public, folded under Changes (+) like the other folded sections: added, edited (with what it said before), deleted (with what it said), removed (redacted). Names are the editor's member name, or "The editors" for the owner account.
- Migration 20261201000001_about_entries.sql: about_entries (public read, editors insert and update; no direct deletes, they go through about_delete so the log records who). The log reuses audit_log via the existing touch_and_audit trigger; audit_log stays editors-only and the public reads it through about_for(p_entity), which also returns the entries with names. Who and when are stamped by a trigger (about_stamp). Tested as editor, signed-in non-editor and visitor (rolled back). Security advisor: about_stamp execute revoked.
- Loaded per entry when it opens, so the map's own load and the offline copy are unchanged.
- Reworked after D's review on preview (1 Dec 2026): no heading (profiles don't have one), nothing shown when an entry has no About entries (editors included), and the change log moved to the very foot of the entry as a small "+ Changes (n)" fold, beside the editors' Add to About link.

## 0.3.47 (30 November 2026)

News and Media told apart (D, 30 Nov 2026: one is curated business news, the other wider aggregated coverage; keep the Media page and the stories' mechanics as they are, change the wording).
- The News page (#yacht-racing-news) is titled Yacht racing news, in two labelled parts: Business news (the editors' stories, unchanged: tagging, Featured, Add a story, plain page and RSS) and From the media (the newest 10 pieces from the outlets' feeds, at most 2 a title, marked as not checked by the editors, with More on the Media page). Feed items load only when the page opens.
- A story list filtered to an entry reads "Business news tagged with …".
- Overview: In the news says it's business news picked by the editors.
- /news plain page: intro says business news curated by the editors.

## 0.3.46 (30 November 2026)

- Feeds function (deployed 30 Nov 2026, version 7): RSS items with no link and a non-link guid (Buzzsprout podcasts) are no longer dropped. An empty link used to resolve to the feed's own address and fail the own-site check; now such items link to their Buzzsprout episode page (from the enclosure), or the show's site for other hosts, and count as the feed's own. Guid falls back to the enclosure address. Bar Karate Podcast feed added (https://feeds.buzzsprout.com/392416.rss).

- The map filter bar is hidden on pages with no map (D, 30 Nov 2026: on #media it just confuses things): the Media page and the editor dashboard on all screens, and on phones also while a form or task has replaced the map. A `nomap` / `nomapm` class on body, set in render().
- Media page filter (D, 30 Nov 2026: it didn't seem to work, built when the page was a directory of titles rather than mostly news): Latest from the media is rebuilt from every piece held (about 10 per feed, not just the newest 3 per title), newest first, up to 60; titles match on all their pieces' headlines; the featured title hides while filtering; headings over empty sections hide; Show more hides while filtering.

## 0.3.45 (28 November 2026)

The Media page reworked (D, 28 Nov 2026: the map matters less on this page; go "upstream" and pull in the outlets' own feeds).
- Media feeds: editors add up to 3 RSS or Atom feeds per media title (website, Substack, podcast, YouTube channel) on the title's entry (Feeds, Add a feed). Pasting the site, Substack, podcast page or YouTube channel is enough: the feed is found from the page. A preview of the newest 5 items shows before it's saved.
- The new feeds Edge Function reads every feed hourly (pg_cron, media_feeds_check at :37) and keeps each feed's newest 10 items in media_items: headline, link, date, a snippet of about 220 characters with no HTML, article/episode/video and running time. Never the full piece or the audio. Polite fetching (If-None-Match / If-Modified-Since); a feed failing 6 times in a row is tried once a day until it works again. Editors see "Not working" on the entry and a count on the Media page, and can Check now.
- Media page: full width, no map (See media on the map opens the Media lens); "Latest from the media" merges every title's pieces newest first (15, Show more to 60) with snippets; titles are cards with their newest 3 pieces, most recently active first. The latest piece set by hand still shows when a title has no feed or it isn't in the feed. The filter also searches headlines.
- Featured title at the top of the Media page (D, 28 Nov 2026: Yacht Business, front and centre): a features row in a new 'media' slot (features_slot_check widened), with its newest 4 pieces and a Visit button; its card also leads the titles. Changed like Featured.
- Feeds keep only their own site's pieces (Sailing Anarchy's feed carries Seahorse articles) and drop Substack's standard subscribe lines from snippets. When a podcast feed and the site's feed carry the same piece, it's shown once, with the running time and the site's standfirst. At most 3 pieces a title in the combined list.
- First feeds (28 Nov 2026): Yacht Business, Yacht Racing Life (podcast and site), Rule 69, Yachting World, Scuttlebutt, Sailing Anarchy, Live Sail Die, yachtracing.biz. Then PlanetSail and The Foil from their YouTube channels. Seahorse has no feed (its /feed answers 404).
- YouTube Shorts are left out (D, 28 Nov 2026): a channel's feed becomes its long-form uploads playlist (playlist_id=UULF…, no Shorts), done automatically when an editor adds a channel; titles tagged #shorts are skipped too.
- Pictures (D, 28 Nov 2026): each piece shows its share picture, from the feed (media:thumbnail, media:content, an image enclosure, the first picture in the content) or else the page's Open Graph og:image / twitter:image, a WordPress featured image (wp-post-image, then the site's /wp-json API), or schema.org structured data, looked for once per piece (media_items.image_url: null not looked, '' none found). Linked from the outlet, not copied; no referrer sent; lazy-loaded; a picture that fails is dropped. No picture: the title's logo if it has one, else a navy tile with its name. Thumbnails in the combined list and on entries, a picture grid in the featured title, a banner on each title card.
- Privacy notice: a Media page pictures section (pictures load from the outlets' sites, which see the visitor's IP; no referrer sent).
- Feeds at launch: Yacht Business (featured), Yacht Racing Life (podcast and site), Rule 69, Yachting World, Scuttlebutt, Sailing Anarchy, Live Sail Die, PlanetSail and The Foil (YouTube), The Sailing Podcast (Shirley Robertson, YouTube). yachtracing.biz's feed removed (archived site).
- Media titles' entries show "Latest from <title>" (newest 3) when they have a feed.
- Feed items load only when the Media page or a media title opens, so the map's own load is unchanged.
- Migration 20261128000001_media_feeds.sql (media_feeds, media_items; public reads items only, editors read feeds; no direct writes). Function supabase/functions/feeds. Vault secrets feeds_secret and feeds_url, and the cron job, are set up once per project (see the end of the migration).
- Still to decide (roadmap, 13 Nov 2026): feed pick-up was planned as a paid feature. For now editors set feeds for any title; the paid part could be titles' own owners and managers setting their feed.

## Unreleased: welcome email (19 November 2026)

- The welcome email (welcome Edge Function, redeployed 19 Nov 2026) now invites new members to The Dark Blue Book's WhatsApp community: optional, for news and announcements from the editors only for now. The link (https://chat.whatsapp.com/KqLpMwiny6O0f6Sr7qNgvC) can be changed with the WHATSAPP_INVITE secret without a code change. The app's fallback (send from the editor's own inbox) carries the same line.

## 0.3.44 (18 November 2026)

Faster sign-in on slow connections (D, 18 Nov 2026: the map loaded first, so on a slow connection it took a while to work out who was signed in).
- start() now runs the sign-in check alongside the book download instead of after it (and after profiles and stories). With a saved copy on the device, the signed-in view renders as soon as the check answers, without waiting for the book.
- checkAuth makes its requests in parallel: the user check, the editors check and the member record together (user id and email read from the token), then editor counts, audit, roles and the member's organisations together. Before, these were about ten requests one after another.
- The account button paints from the device before anything loads: "Sign in" or the member's first name (kept in localStorage as dbb-name, cleared on sign-out), and Join is hidden for signed-in people.
- Tried locally with a mocked database (book delayed 3 s): signed-in name shows at once, a bad token falls back to Sign in, no errors. On the preview branch first.

## 0.3.43 (18 November 2026)

- Job ads can belong to teams and clubs as well as organisations (decided 18 Nov 2026). Events still can't: their organiser posts. Migration 20261118000001_jobs_teams_clubs.sql (job_save's type check); applied to live 18 Nov 2026 without the sandbox, at D's call.
- App: team and club entries show their open jobs and, for editors, the management view and Post a job; the editors' organisation picker on the post form also offers teams and clubs.
- Teams and clubs can't be claimed yet (claims are organisation-only), so for now only editors post for them.
- Book: The Ocean Race SLU added as an organisation (organiser of The Ocean Race), to hold its job ads.

## 0.3.42 (18 November 2026)

- Applications on phones: D couldn't find Accept on mobile (18 Nov 2026). It was at the very bottom of a long, separately scrolling panel, where a phone browser's toolbar or home bar can cover it. Accept and Decline now also appear near the top of the review page (Accept submits the same form, using the person and roles ticked below). On phones the page uses the visible height (100dvh) and the panel has extra bottom room (plus the safe-area inset).

## 0.3.41 (17 November 2026)

- Job ads: basic formatting in the description (decided 17 Nov 2026): **bold**, bulleted lists (lines starting "- " or "• ") and numbered lists ("1. "). Stored as plain text with these marks and turned into formatting when shown; everything else is escaped, and nothing is ever made a link. The post form has Bold, • List and 1. List buttons and a live "How members will see it" preview. Snippets drop the marks.
- Job ads have their own addresses: app.darkbluebook.com/#job-<first 8 characters of its id> opens Jobs with that ad (open for members; its sign-in prompt for the public), and the address bar follows the ad opened. Shareable plain page app.darkbluebook.com/jobs/<8 characters> (built on Cloudflare, like /jobs): the public teaser with the ad's own title and share preview, See the full ad (into the app) and Apply to join; "no longer open" once it's gone. Copy link on each ad (members) and on the management view copies the shareable one. /jobs list items link to their pages.
- Job descriptions show a live character count (30 to 5,000) and the length is checked before sending.
- Book: SailGP added as an organisation (organiser of Rolex SailGP Championship), and the 21 people's roles that were on the championship (staff, commentators, co-founders, backer) moved to SailGP. Sponsors, suppliers, teams and events stay on the championship.

## 0.3.40 (17 November 2026)

First of the 0.4 paid features, shipped within 0.3 (relabelled from 0.4.0 on 17 Nov 2026: 0.4.0 is kept for when the paid features are all in).

Job board, and the paid flag. Migration 20261117000006_jobs.sql; remind Edge Function redeployed (job expiry emails). Tried on the sandbox 17 Nov 2026.

- Paid flag: members.tier ('free' or 'paid'), set by editors from a member's entry (set_member_tier) until payments arrive in 0.5.
- Jobs (jobs table, no direct access; everything through database functions):
  - Public and applicants not yet accepted: jobs_public, a teaser (title, location, workplace, type, date posted). No organisation, salary, description or way to apply (decided 17 Nov 2026).
  - Accepted members, signed in: jobs_full adds the organisation, salary, description, closing date and how to apply (a link or email; applying happens elsewhere). Who sees full ads is decided in one place, can_see_jobs(), so it can become paid-only later. Editors also see who posted.
  - Organisation entries show their open jobs to members only.
  - Posting: editors, or owners and managers of the organisation who are paid members (can_post_jobs). Up to 5 live ads per organisation (job_limit); 20 new ads a day per member. Fields: title, location, workplace (on site, hybrid, remote), type (full-time, part-time, contract, freelance, crew, internship), salary or rate (optional), description (30 to 5,000 characters), how to apply, closing date (optional). Owners, managers and editors can edit and close ads; paid managers and editors can reopen expired ones.
  - Expiry: 30 days, or the closing date if sooner. A few days before, the member who posted gets one email (remind Edge Function, through the hourly housekeeping job) with a one-click link, app#job-extend=<token>, to keep it open another 30 days without signing in (job_extend_by_token; hashed, single-use). Expired ads can still be kept open from that link for a week; closed and expired ads are deleted after 180 days.
- App: Jobs in the top bar and menu, at #yacht-racing-jobs, with type filters; Latest jobs (newest 5) on the overview under Coming up, with the organisation for members only; full ads expand in place with Apply now; Post a job on the Jobs page and on the organisation's entry, with live count (n/5) and expired ads to reopen; an editors' New job ads tile on the dashboard; a Paid member switch on members' entries (editors only). Jobs are never stored in the offline copy.
- Ads in the members' list show a snippet of the description (about 160 characters, cut at a word) until opened. Opening an ad centres the map on the organisation (members only: the public never learns who's hiring).
- Managing (migration 20261117000007_job_stats.sql): an organisation's owners, managers and editors see a management view on its entry: each ad with when it was posted, when it comes down, how many members opened it (a count) and who clicked Apply now (job_events, once per member per ad, not counting the organisation's own people or editors). Decided 17 Nov 2026: the hirer sees the list of members who clicked Apply, with links to their entries (job_applicants), as a trust signal; members are told under the button, with Edit, Take down and, for expired ads, Reopen. The book can't see who actually applied, since that happens on the employer's site or by email. Owners and managers get a "Manage <organisation> jobs" button on the Jobs page.
- Plain page app.darkbluebook.com/jobs (built on Cloudflare, like /news; in the sitemap): the public teaser only, for search engines and AI tools, with links into the app. No JobPosting structured data, since Google requires the hiring organisation, which is members-only. Linked from the Jobs page. Its Apply to join button opens the application form via the new #apply deep link (app.darkbluebook.com/#apply; signed-in people get their account instead).
- Sign-in return: clicking Sign in remembers where you were (an entry, Jobs, News or the calendar, and on Jobs the ad you'd clicked); after opening the emailed link on the same device, the app goes back there (and opens that ad) instead of the overview. Kept 2 hours, in the browser only. Public job titles are now clickable, showing a Sign in / Apply to join prompt for that ad.
- Privacy notice: a Job ads section.

## 0.3.39 (17 November 2026)

Confirm links that last. Migration 20261117000005_confirm_links.sql; apply and remind Edge Functions redeployed.

- The confirm-your-email link was a Supabase sign-in link, which expires after an hour: too short for an email people may open the next day. The application email and the 5-day reminder now carry their own link, app.darkbluebook.com/#confirm=<token>, which only confirms the email (moves the application to pending). It doesn't sign anyone in, so it can safely work until the application is confirmed or deleted (up to 7 days, or 2 days after the reminder), on any device.
- Tokens: 32 random bytes, stored only as a SHA-256 hash (application_tokens, no direct access); made by application_token_new (service role); used by confirm_application_token (anyone holding the link). All an applicant's tokens go once one is used or they confirm by signing in; they're deleted with the application.
- The application email is now sent by the apply function through Resend ("Confirm your email for The Dark Blue Book", signed Dave). Without the Resend key (the sandbox), or if Resend fails, it falls back to the one-hour sign-in link as before. Signing in still confirms too.
- App: #confirm=<token> opens a page saying the email is confirmed (or that the link was used or has expired, with Sign in and Apply); the after-apply message says the link works for 7 days on any device.
- Sign-in links for members and editors are unchanged (one hour).

## 0.3.38 (17 November 2026)

Application reminders. Migration 20261117000004_application_reminders.sql; new remind Edge Function; hourly pg_cron job application-housekeeping. Tried on the sandbox 17 Nov 2026.

- Fix: unconfirmed applications were only cleared when someone else applied (inside submit_application), so they could sit well past the week the privacy notice promised. Clean-up now runs hourly (applications_housekeeping, via pg_cron).
- Reminder: 5 days after applying, an applicant who still hasn't confirmed gets one email (remind Edge Function, through Resend) with a fresh one-time sign-in link, made with the Auth admin generate_link so Supabase doesn't send its own email; the original link expired after an hour. Opening it signs them in and the app confirms the application as before. The email names the date the application will be deleted and points to app.darkbluebook.com/#sign-in for another link.
- Deletion: at 7 days, and never sooner than 2 days (47 hours) after the reminder; at 14 days whatever happened, as a backstop. Editors' accounts are never deleted. Re-applying while unconfirmed restarts the clock (reminder_sent_at cleared).
- members.reminder_sent_at; editors see "Reminder sent <date>" in the Email not yet confirmed list.
- The remind function checks callers against Vault's remind_secret (remind_key_ok), so it needs no secret of its own; Vault's remind_url holds its address. pg_net installed on live for the call. Without RESEND_API_KEY (the sandbox) it sends nothing and marks nobody.
- New #sign-in deep link opens the sign-in form (or your account if signed in).
- Privacy notice: "How long we keep it" describes the reminder and the 2 days after it.

## 0.3.37 (17 November 2026)

- Editor dashboard: the Supabase usage tile and the Latest changes tile swap places (usage after the queues, latest changes last). Shipped straight to live.

## 0.3.36 (17 November 2026)

- Account menu: when signed in, the name at the top right opens a small menu (your name, Your profile, Invite people for members, Sign out) instead of going straight to the profile. Signed out it still says Sign in. Invite people moved there from the top navigation and the phone menu. Closes on Escape or a click elsewhere.
- Points easier to find: the account menu has Points with the balance, and the top of the profile says "You have N points. See your points"; both jump to the Points section.

## 0.3.35 (17 November 2026)

Referrals, tied to points. Migration 20261117000003_referrals.sql applied to live 17 Nov 2026; apply Edge Function redeployed to live (version 3).

- Every member gets a personal invite link (app.darkbluebook.com/?ref=xxxxxxxx) on an Invite people page (#invite), with Copy (and Share on phones), and a count of who joined, who is waiting and points earned from invites. Members reach it from Invite in the top bar and menu, a box at the top of their profile, and a button on their own entry.
- Opening an invite link goes straight to the Apply form (unless already signed in), remembers the code for 90 days on that device and tidies it out of the address bar. The top of the Apply form says "You were invited by <name>"; the application is tied to the referrer when it's sent (the apply Edge Function calls apply_set_referrer, service role only), so it doesn't matter which device the applicant confirms on; set_referrer on confirming stays as a fallback (once, own undecided application only, not yourself).
- Editor approval stays: when an editor accepts the application, the database pays the referrer the 'referral' reward (100 points to start), once per person referred, and only while the referrer is still a member. The history reads "+100 Referred a new member: <name>".
- Editors see "invited by <name>" on the applications list and the review page.
- Rewards tile on the editor dashboard lists the earning rules; the owner can change an amount or switch a rule off (set_points_rule), applying from then on. Editors can see switched-off rules.

## 0.3.34 (17 November 2026)

- Search fix: the header search took the first 8 matches A to Z across names and notes, so an entry whose name matched could be crowded out by entries that only mention it in their note (IMOCA was beaten by a dozen IMOCA teams starting A to G). Name matches now come first, ranked as in the link-form pickers (exact, starts with, word starts, initials), then note matches A to Z; accents are ignored in notes too.

## 0.3.33 (17 November 2026)

The first way to earn points. Migrations 20261117000001_points.sql and 20261117000002_points_rewards.sql applied to live 17 Nov 2026; the 2 members who already had photos received 10 points each.

- Earning rules live in points_rules (key, points, label, active), readable by anyone; amounts change there without touching the app. First rule: profile_photo, 10 points, "Added a profile photo".
- Given automatically by the database when a member's photo is saved (trigger on members), once per member: a unique index on rewards means removing and re-adding a photo doesn't pay twice. Backdated for members who already have a photo. Only the database can give rewards; members and visitors can't call points_reward().
- The profile checklist shows "+10 points" next to Add a photo; the Points section mentions it until earned, and the history reads "+10 Added a profile photo" (Reward).
- Terms line on the Points section and in the privacy notice: points have no cash value, can't be transferred, and how they're earned and used may change. Decided 17 Nov 2026: no expiry.

## 0.3.32 (17 November 2026)

Rewards points, the basic mechanism.

- A points ledger (points_ledger): each change is a row (member, amount, reason, note, when, by whom); the balance is the sum. Rows are never edited or deleted; whole numbers only; no monetary value. Only accepted members can have points, and they're deleted with the account.
- Written only through database functions: points_adjust() for editors (award or deduct with a required reason; the balance can't go below zero). my_points() for a member's own balance and history, member_points() and points_recent() for editors. Members can read only their own rows; nobody can write to the table directly.
- Members see their balance and history under Points on their profile. Editors see a member's points and Award / Deduct controls on the member's entry (editors only), and a Recent points tile on the dashboard.
- How points are earned (referrals first), what they're for and how they're redeemed are left for later and will write to the same ledger.
- Privacy notice: a Points section.

## 0.3.31 (14 November 2026)

- Share previews: the app had no Open Graph or Twitter tags, so shared links showed a bare text snippet. Added og:title, og:description, og:image and a summary_large_image card, with a 1200×630 share image (app/og.jpg: the title, tagline and sail icon on navy). The /news page uses the same image.
- Every app link still shares the same card, because entries live after the # and the server never sees which one; per-entry previews need per-entry share pages (roadmap).

## 0.3.30 (13 November 2026)

Freelance photographers. Migration 20261113000001_freelance_photographers.sql applied to live 13 Nov 2026.

- Photographers are the one standalone media role (decided 13 Nov 2026): writers come in as contributors to a title, presenters and commentators are commercial arrangements, videographers work through companies.
- A "Freelance photographer" box on a person's entry form (stored as the media sector plus the photographer tag; the database allows nothing else on people). Their entry reads "Freelance photographer".
- Media page: a Photographers list with each photographer's clients, and the Photographer filter covers them alongside photo-agency titles.
- The Media map view includes freelance photographers, even with no links.
- Linking someone to the Media cohort still works but is no longer needed.

## 0.3.29 (13 November 2026)

- A fourth lens above the map, Media, next to Everything, Money and People: only links that touch a media title (media sector ticked), so the titles, the people who work for them and their partnerships. Remembered like the other lenses.

## 0.3.28 (13 November 2026)

- Media page: a plainer introduction for visitors ("The magazines, websites, channels and podcasts covering yacht racing, and the people behind them"). The rules for what counts as media now show to editors only.

## 0.3.27 (13 November 2026)

Latest piece. Migration 20261112000003_latest_piece.sql applied to live 13 Nov 2026.

- Media outlets (media sector ticked) can show their newest video, podcast episode, article or gallery: link, title, kind and optional date. Shown on the outlet's entry as "Latest video" (etc.) and in the Media cohort, under the outlet and in a "Latest from the media" list at the top, newest first.
- Only registered media can set it: the outlet's owners and managers (after a claim) and editors, through set_latest_piece(), which also refuses non-media entries and anything but an https link. Entered by hand, free; picking it up automatically from the outlet's feed is planned as a paid feature.

## 0.3.26 (13 November 2026)

The Media cohort. Migration 20261112000002_media_chapter.sql applied to live 13 Nov 2026. Titles start untagged on live; editors add tags.

- Media in the top bar (desktop) and menu (phones), at #yacht-racing-media, like the media chapter of the printed book.
- Rule (decided 12 Nov 2026): only entries with the media sector ticked count, and the people linked to them. People who work for a team, event, club or agency (press officers, comms leads, an event's presenter) don't appear unless they also belong to a media outlet. A person becomes media through an outlet: e.g. Shirley Robertson once her podcast is in the book.
- Titles (media-ticked entries) in one A to Z list, each listed once, with its people and partnerships. Titles can carry any number of tags (website, YouTube channel, podcast, magazine, newsletter, TV and video, production company, publisher, photographer, agency, social media, other), shown as labels and used as filter buttons; separate type boxes didn't work because titles are several things at once (decided 13 Nov 2026). Then a Freelance list (people linked to the Media cohort itself) and an A to Z of people. A text filter narrows everything.
- A new kind of entry, Cohort (stored as type 'group'). Cohorts and their links aren't drawn on the map; opening one shows its page. Media (#media) is the first.
- Media tags on the entry form for media organisations (tick all that apply).
- The sandbox refresh keeps the sandbox's own entries (test accounts, Media).

## 0.3.25 (12 November 2026)

News readable by search engines, AI tools and feed readers.

- app.darkbluebook.com/news: every story as plain HTML built on Cloudflare's side (app/_worker.js), so it can be read without JavaScript. Each story links to the source and to the entries it tags in the app. Includes schema.org NewsArticle data and a canonical link. Cached for 10 minutes.
- app.darkbluebook.com/news.xml: the same stories as an RSS feed (latest 100).
- Only /news and /news.xml run the worker (_routes.json); everything else is still static.
- robots.txt and sitemap.xml added (/, /news, /privacy). Preview, sandbox and other pages.dev addresses send noindex, so only app.darkbluebook.com is indexed.
- The app links the RSS feed in its head, links the plain page and feed from All news, and tells visitors without JavaScript where the news is.
- The offline service worker leaves /news to the network, so it never replaces the app's saved page.

## 0.3.24 (12 November 2026)

Sandbox.

- A second Supabase project, dbb-sandbox (kttiojuuynaznqrcwbyy, London), with the same structure as live, built from supabase/migrations, and the apply, welcome and notify functions. No email key is set there, so it never emails anyone.
- It holds a copy of the public book (entries, links, Featured, stories and tags), read from the live site's public API. No members, accounts, applications, reports or searches are copied, and member account references on entries and links are blanked. Refresh with supabase/sandbox/refresh_from_live.sql: select sandbox.book_fetch(); wait a few seconds; select sandbox.book_import();
- The app picks its database from its address: app.darkbluebook.com, preview.dbb-2k3.pages.dev and dbb-2k3.pages.dev use the live book; every other address (the sandbox branch at sandbox.dbb-2k3.pages.dev, experiment branches, one-off deployment links, local testing) uses the sandbox, labelled SANDBOX.
- Photos and logos aren't copied, so they don't show in the sandbox.
- Two sandbox test accounts with passwords, so editor and member views can be tried without email: editor@example.com (owner) and member@example.com (member, with a crew role on Rockwool Racing). On sandbox addresses only, the sign-in form has a password field; live and preview sign-in are unchanged (emailed link only).

## 0.3.23 (12 November 2026)

Editor dashboard.

- A dashboard for editors at app.darkbluebook.com/#dashboard, linked as Dashboard in the top bar on desktop, in the menu on phones, and first in the overview's editor buttons (which otherwise stay as they were). On desktop it uses the full width, without the map.
- Tiles, each showing its latest 5 with Show all: applications waiting, claims waiting, open reports and feedback, latest changes, most searched for and searched-for-not-found (30 days), member-added entries to check, entries with no links, and teams, clubs, organisations and events with no people. Each queue tile opens its full list. Quick actions: New entry, New link, Add a story, Refresh.
- Supabase usage against the Free plan: database size (500 MB), file storage (1 GB) and active users over 30 days (50,000), with a warning across the top from 80% and red when over. Egress (5 GB a month) isn't visible from inside the database; the tile says to check the Supabase dashboard. New editors-only database function usage_report().
- What's new entries can be marked editors-only; this one is.

## 0.3.22 (11 November 2026)

Desktop navigation, like phones.

- Desktop top bar, row 1: the title, Calendar and News (underlined when open), search, Join or your name, and the menu button. Row 2: the map filters (Everything / Money / People, series, year).
- The menu button now shows on desktop too, with the same contents as on phones: What's new, Send feedback, Install app (where the browser offers it), Privacy and Contact us (WhatsApp, LinkedIn, Facebook, Email), then © and version. Calendar and News are in the menu on phones only, since desktop has them in the top bar.
- The footer bar is gone; the map gets the space.
- What's new entry added.

## 0.3.21 (11 November 2026)

What's new.

- A What's new page at app.darkbluebook.com/#update: plain-English notes on what's been added and changed, newest first, with the latest version marked. Opened from the menu, the footer, or the version number next to the title (now a link). Copy link.
- Notes for editors-only features show only to signed-in editors.
- The notes live in the UPDATES list in app/index.html; add an entry with each release that goes live. This file keeps the technical detail.

## 0.3.20 (11 November 2026)

Installable and readable offline.

- The app can be installed: a home-screen icon (placeholder: the foil-and-book sail) and a full-screen window. Android and desktop Chrome or Edge offer "Install app" in the menu; on iPhone, Share, then Add to Home Screen.
- Works offline, read-only: after each online visit the device keeps the page, fonts, d3 and a copy of the public book (entries, links, stories, public profiles). Without a connection the map, entries, internal links, news, calendar and search all work from that copy, with a bar saying when it was saved. Photos and logos work offline once viewed.
- Opens straight from the saved copy, then refreshes from the network in the background; the map is only redrawn if the book changed. Pages themselves always load fresh when online, so new versions arrive straight away.
- Offline, the bar reads "You're offline: showing the book as saved …" with Try again, and the header shows "Offline" in place of Join and Sign in.
- While offline, forms that send something (apply, sign in, reports, edits) say they need a connection instead of failing. Back online, the book reloads by itself.
- Nothing signed-in or member-only is saved on the device. Privacy notice updated.

## 0.3.19 (11 November 2026)

News stories.

- News is now made of stories: a link, headline and optional date, tagged with any number of people, teams, organisations, clubs and events. A story shows once on All news, listing everything it tags, and on each tagged entry.
- Entries show their latest 3 stories, with "More news" opening All news filtered to that entry. Each story says who else it tags ("Also: …").
- Editors add stories with "Add a story" on All news or "Add news" on an entry (that entry comes already tagged), and tag entries with a type-to-search picker. Adding a link that's already in the book opens that story with the new tags added. Editors can edit or delete any story.
- Featured moves onto the story: the checkbox on All news still decides what shows under In the news.
- The seven existing News links were copied across as stories, with their tags and Featured ticks. Entries can now have any number of stories instead of one.

## 0.3.18 (10 November 2026)

Search log.

- The search box now records, anonymously, which entry someone opens from it, and what they typed when a search finds nothing (after a two-second pause, three characters or more). No account, IP or device is stored. Editors' own searches aren't logged.
- Editors get a Searches report (button beside Claims): most searched-for entries and searches that found nothing, over 7 days, 30 days or 12 months.
- Searches older than 12 months are deleted monthly. Only editors can read the log. Privacy notice updated with a Searches section.

## 0.3.17 (10 November 2026)

Organisation news and featured stories.

- Organisations and teams get a News link, like people: one story each (headline, link, optional date), added by editors from the entry with "Add news". It shows on the entry (below the profile on organisations) and in All news alongside people's stories.
- In the news on the overview now shows the stories editors tick as Featured on All news, newest first, with no limit. Unticked stories don't show. The checkbox is for editors only.
- When an entry's News link is replaced, the old story's tick goes with it; the new story starts unticked.
- The separately written In the news headlines are no longer used. Today's picks that had a News link carry over as Featured (Rockwool Racing, WYRF 2026).

## 0.3.16 (9 November 2026)

- Phone menu tidied: Calendar, News, Send feedback and Privacy at the top; WhatsApp, LinkedIn, Facebook and Email folded under "Contact us" at the bottom.
- News (app.darkbluebook.com/#yacht-racing-news) added to the phone menu and the desktop footer.

## 0.3.15 (8 November 2026)

- Buttons are a lighter blue (#b3cbe8) so the dark text reads on a phone in sunlight.

## 0.3.14 (8 November 2026)

- "Need a source" (the count on the overview) and the "needs source" tag on links are for editors only. The public sees neither.

## 0.3.13 (8 November 2026)

- Buttons are now a mid blue (#779ec9) instead of the grey of the panel's heading bars. Save and other main actions stay dark; Remove and Delete keep a plain background so the red reads.
- "All news" under In the news is a button, like "Full calendar" and the editors' changes list.

## 0.3.12 (8 November 2026)

All news.

- "All news (n) →", a small link under In the news on the overview, opens a list of every News link on the book's entries, newest first (undated ones last). Each shows the headline (opens the story), date, site and the entries it's on; a story on several entries shows once. Copy link, or straight from app.darkbluebook.com/#yacht-racing-news.
- Each entry still holds one News link, so adding a newer story to an entry replaces its old one in the list.

## 0.3.11 (7 November 2026)

- (8 Nov) The title "The Dark Blue Book" at the top left now goes back to the overview.

Calendar.

- Events, editions and rounds can have dates: start, end (blank if only the start is known, the same date for a one-day event) and "not confirmed yet", which shows the month only, "dates to be confirmed". Forward-only: past events don't get dates.
- "Coming up" on the overview: the next five, with "Full calendar".
- Calendar (from Coming up, the menu or the footer, or straight from app.darkbluebook.com/#yacht-racing-calendar, with Copy link): everything ahead, by month, with each event's dates, place and the series or event it belongs to. Filter by series or event, and everything ahead or the next three months. Selecting an event opens its entry and centres the map on it.
- An event's entry shows its dates and place under its name. Editors also see "no venue linked" where there's no venue on the event or its parent: the calendar is built so a travel partner can add "Plan your trip" later, which needs a venue and dates.
- Dates were filled in from the notes for 28 upcoming events, for D to check.

## 0.3.10 (7 November 2026)

- Editors: in the link form, Who, Of and Applies in are now search boxes instead of long dropdowns. Type the start of any word in the name (accents don't matter), then pick from up to 8 suggestions, each showing its kind and country, with the mouse, a tap, or the arrow keys and Enter. Spaces don't matter ("sail gp" finds SailGP) and initials work ("etnz" finds Emirates Team New Zealand). Applies in only suggests events. Swap still works.

## 0.3.9 (7 November 2026)

- Phones: the map hides while the panel shows a form or task (Join, sign-in, your profile, editing entries and links, reports, applications, claims), so forms get the whole screen. It comes back for entries and the overview.

## 0.3.8 (7 November 2026)

- Picking an entry from a link, search or the address now glides the map to centre it. If it's already well in view (for example a dot you just clicked), the map stays put.
- "Latest news" on people's entries is now headed "News" ("Add news" for editors), since a link may be some time old.

## 0.3.7 (7 November 2026)

Layout.

- Desktop: the panel (entries, profiles, forms) moves to the left and takes about 45% of the width; the map is on the right. Text in the panel is capped at a readable width on very wide screens.
- Phones: the map is a band across the top (about 40% of the screen) and the panel scrolls on its own below it, so swiping on the panel never moves the map. "Expand map" gives the map the whole screen; "Show details", or tapping an entry, brings the panel back. The filters (Everything / Money / People, series, year) fold away behind a Filters button, leaving search and the map more room.

## 0.3.6 (7 November 2026)

Latest news on people's entries.

- One "Latest news" link on a person's entry: a headline linking to a press release or story, with the site and an optional date. It only shows when there is one.
- Editors add, change or remove it ("Add latest news" on any person's entry). It's up to editors which stories get one. The idea: press releases and articles that link to people's entries in the book (e.g. app.darkbluebook.com/#bond) get a link back from that entry.
- Separate from "In the news" on the overview.

## 0.3.5 (7 November 2026)

Claims: owners and managers for organisation profiles.

- "Claim this organisation" on organisation entries, for signed-in members whose profile has a photo, a bio and a role (otherwise it says what's missing). The claim gives the connection (staff, owner or director, agency or contractor, other), what they do for the organisation and, optionally, something to help check; only editors see that.
- Editors: Claims (n) beside Applications. Each claim shows the claimant's profile and roles alongside. Approve as owner, approve as manager, or decline. Approving emails the member; declining deletes the claim, with no email.
- Owners and managers edit the organisation's profile (logo, description, links), free until paid tiers launch. Owners also see People: they invite managers by the email they sign in with (the invited member is emailed and accepts on the entry or their profile) and remove managers, for example when the organisation changes PR agency. The owner gets the same answer whether or not the email belongs to a member.
- Editors have the final say: they approve every claim, can change anyone between owner and manager, and remove anyone. Anyone can step down.
- Who manages a profile isn't shown publicly; a commercial link (X is PR agency of Y) covers that.
- Members see their organisations, claims and invitations on their own profile.
- A new notify Edge Function sends invitations and claim-approved emails.

## 0.3.4 (7 November 2026)

Organisation profiles.

- Organisation entries can have a profile at the top of the entry: logo, a short description (About, up to 500 characters), website, LinkedIn, Instagram, another social link and a public contact email. Empty parts don't show, so organisations without a profile look as before.
- Editors: "Add a profile" or "Edit profile" on any organisation. Logos are fitted inside a 400px square in the browser (not cropped), keeping transparency, and stored in Supabase Storage; only editors can add or remove them.
- Organisations only for now: yacht clubs, teams and events will need their own kinds of profile. Owners and claims come with paid organisation editing in 0.4; until then editors look after organisation profiles.

## 0.3.3 (6 November 2026)

Member roles and member content.

- Your roles, on the profile: members add roles to any team, club, organisation or event in the book, and change (current or past, years) or remove the roles they added. Roles from the editors stay as they are; members use Report an error on their entry.
- If it isn't in the book, members add it: team, yacht club, organisation or event, with an optional country and, for organisations, an optional sector. "Other" is now a twelfth sector, with a short "What does the business do?" that only editors see. Before adding, the app suggests close matches already in the book ("Did you mean…").
- Members never set a source. Every member-added link reads "added by member" and is never a link. Web addresses, emails and handles are refused in anything a member types (roles, names), so links stay on profiles.
- Member content on the map: dotted lines for member-added links, a dashed ring for member-added entries, and "added by member" in entry panels. It's shown by default; "Added by members: shown/hidden" in the legend switches it off.
- Editors: "Mark as checked" on a member-added entry makes it editorial. Editors can still edit or remove anything. (A "Checked" button on members' roles was removed after release: a member's own roles stay theirs to change. Verified roles may come back as a paid feature.)
- Limits: 20 new roles and 10 new entries per member per day. A member-added entry is removed with the last role that uses it.

## 0.3.2 (6 November 2026)

Member profiles.

- Your profile: signed-in members open their profile from their name at the top right. Photo, bio, LinkedIn, Instagram, other social or website, a contact email (separate from the sign-in email) and WhatsApp or mobile.
- Who sees what, one switch per field: name, nationality and roles always; photo, LinkedIn and other social on by default, for everyone; contact email and WhatsApp off by default, and for paid members only once paid membership starts (nobody sees them before then).
- Finish your profile: a checklist above the profile (add a photo, check what's visible, review your bio, see yourself on the map) that goes once done or dismissed. Members signing in by link land on their profile until it's done.
- Photos are cropped to a 400px square JPEG in the browser before upload, which also strips location and camera data, and stored in Supabase Storage. Members can only add or remove their own. A plain silhouette stands in until there's a photo.
- Members' entries on the map now show their profile: photo, "Member since", bio and links, as their switches allow. Members see "Edit your profile" on their own entry.
- The owner can make a member an editor, or remove the role, from the member's entry.
- Send feedback fills in a signed-in member's name.
- Fix (6 Nov, after release): on a slow connection, clicking Save again no longer saves twice. Each form is locked while its save and the reload after it are under way, and the database refuses an exact duplicate link (same entries, role, context and dates).
- Fix (after release): accepting someone who claimed an existing entry no longer duplicates the links the book already has. Roles already in the book show as such in review and are skipped. The 8 duplicate links on David Fuller's entry were removed.
- Photo guidance (added after release): a clear, recent photo of your face, head and shoulders; not a logo, boat, animal or group shot.
- Closed reports are deleted automatically 12 months after being closed (monthly job), as the privacy notice says.

## 0.3.1 (6 November 2026)

Privacy.

- Privacy notice at /privacy.html: who runs the book (Aquitude Group Limited), what's held about people in the book and about applicants and members, why, who sees it, how long it's kept, the providers used, and how to use your rights (privacy@darkbluebook.com). Linked from the footer, the menu, the Apply form and the report form.
- Apply: a required tick box, "I'm 18 or over, and I've read the privacy notice".
- Fonts are served from the app itself instead of Google Fonts, so visitors' IP addresses no longer go to Google. Same fonts, same look.

## 0.3.0 (6 November 2026)

First step of 0.3: applications.

- Header: Apply button and Sign in at the top right (Join on mobile). Sign in left the footer and menu; once signed in it shows the member's first name, or Account, and opens their account panel.
- Apply: name, email (sign-in only, never shown), nationality (one, required, from a fuller list), at least one role (team, club, organisation or event from the book, or typed if it isn't there; current or past with years), LinkedIn, WhatsApp/mobile, Instagram, other social, bio, connection to the sport, teams and events worked with, referred by. As the applicant types their name, the app suggests matching people already in the book ("Is this you?"); picking one fills in their roles from the book. Matching copes with accents, middle names and common nicknames.
- Applying creates the sign-in account and emails a one-time link (public sign-up stays off; a new `apply` Edge Function does it). Opening the link confirms the email and shows "Your application is being reviewed", with the date applied. Applicants can edit or withdraw (which deletes their details) and browse the map. Unconfirmed applications are deleted after a week.
- Editors: Applications (n) beside Reports. Each application shows everything given, links to LinkedIn, Instagram and WhatsApp, possible matches in the book, and an editor-only note. Accept puts them on the map in one step: a new person entry or the one they claimed, any organisation that wasn't listed (matched to an existing entry or added as new), and a link for each role (sourced "Member application"). Decline deletes the application and account, with no email.
- Accepting sends the welcome email automatically through Resend (a new `welcome` Edge Function, editors only): from "Dave at The Dark Blue Book", replies to editor@darkbluebook.com, sent once per member. If it can't send, the app says why, with Try again and a send-it-yourself fallback.
- New tables `members` and `member_notes`; applications are only written through database functions, so applicants can't change their own status.

## 0.2.7 (5 November 2026)

- Sign-in with an email that has no account now says so plainly ("There's no account for …") instead of showing Supabase's "Signups not allowed for otp".

## 0.2.6 (5 November 2026)

- Section headings in the side panel (Featured, In the news, Latest changes, Role, People, Commercial, Structure, Past, Timeline) are larger and sit on a grey band, so sections are easier to tell apart.

## 0.2.5 (5 November 2026)

- Latest changes is back, for signed-in editors only. It reads the audit log, so it shows additions, edits (naming the fields changed) and deletions, newest first, each marked app or intake. Ten show by default, up to forty on request.

## 0.2.4 (5 November 2026)

- Link form: help with direction. A one-line rule under the heading; a live sentence reading the link back ("Ichi Ban races in class Volvo 70"); a warning with a Swap button when the book usually has that pair of kinds the other way round; and the usual roles for the pair as one-click suggestions, which also set the kind of link. Suggestions and warnings come from the book's own links, so they keep up as it grows.

## 0.2.3 (5 November 2026)

- Latest changes removed from the overview. It could be gamed once members add their own content; an Upcoming events block will take its place.

## 0.2.2 (5 November 2026)

- "Report an error" on every entry. The reader picks the entry itself or one of its links, says what's wrong, and gives their email (required) and optionally a name.
- "Send feedback" in the footer (desktop) and the menu (mobile), open to anyone; email required.
- Both land in one editor queue: signed-in editors see "Reports (n)" with the open count, can open the entry concerned, mark a report done, reopen it or delete it. Only editors can read reports.
- New `reports` table. Anyone can send; a hidden field catches simple bots, and new reports are refused once 60 have arrived in an hour.

## 0.2.1 (4 November 2026)

- Links that haven't started yet are no longer filed under Past. They show with current links, marked Upcoming and dated "from 2027". Past now means ended.
- The Year slider runs up to the latest year anything in the book starts (2028 for now; contract end dates don't count), still starting on the current year.

## 0.2.0 (3 November 2026)

- Editor sign-in: "Sign in" in the footer (desktop) and the menu (mobile) sends a one-time sign-in link by email. No passwords. Only accounts added in Supabase can sign in, and only accounts in the editors table can change the book.
- Editors can add, edit and delete entries and links from the app. Changes save straight to Supabase and are logged in the audit log.
- New links get the next l-number automatically (database default).
- Country is picked from a list of the codes the book uses (World Sailing style: GBR, SUI, GER, NED). If a save is refused, the message says which field to fix.

## 0.1.10 (3 November 2026)

- The Year slider starts at 2010 instead of the oldest dated link (1857). Older links still show under All time.

## 0.1.9 (3 November 2026)

- On a person's entry, the People group is headed "Role".

## 0.1.8 (3 November 2026)

- Entry panel: link groups show only links current in the selected year. Earlier ones move to a collapsed "Past" group at the bottom.

## 0.1.7 (3 November 2026)

- Entry panel: every link group (People, Commercial, Ownership, Structure) is collapsible, with a count. The first group with links opens by default; the rest start closed.

## 0.1.6 (3 November 2026)

- Entry panel: link groups in the order People, Commercial, Ownership, Structure. Timeline moved to the bottom and collapsed by default.

## 0.1.5 (3 November 2026)

- Anywhere other than app.darkbluebook.com (the preview site), the browser tab reads "[Preview] The Dark Blue Book" and a PREVIEW badge shows next to the version.

## 0.1.4 (3 November 2026)

- Overview panel: "Featured" (one curated entry with its partners and people) and "In the news" (three curated entries with a headline), above Latest changes. Picks live in the `features` table.

## 0.1.3 (3 November 2026)

- Overview panel: "Latest changes" (the three people and three organisations most recently linked) replaces the sponsor and multi-role lists.

## 0.1.2 (3 November 2026)

- Contact links (WhatsApp, LinkedIn group, Facebook, email): a footer bar on desktop, a menu button in the header on mobile.

## 0.1.1 (3 November 2026)

- "Season" renamed "Year" in the header slider and the overview heading.

## 0.1.0 (3 November 2026)

First public release at app.darkbluebook.com (www.darkbluebook.com and darkbluebook.com redirect to it).

- Map reads live from Supabase (London): 884 entries, 1,250 links, imported from the claude.ai book.
- Nine kinds: person, team, club, organisation (with sectors), event (with level: series, event, edition, round), entry, class, venue, record.
- Deep links: `#<entry id>` opens an entry; the address bar follows clicks; Back and Forward work; Copy link button on each entry.
- Database: public read of curated entries and links, editor-only writes, audit log of every change.
- Hosted on Cloudflare Pages from this repository; every commit to `main` deploys.

Known limits: editing still happens in the claude.ai book; Supabase is refreshed by re-running `supabase/import_book.sql`.
