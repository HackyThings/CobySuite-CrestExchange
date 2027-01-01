# Changelog

All notable changes to Coby's Crest Exchange are documented here. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), version numbering follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.5] - 2027-01-01

### Changed

- Updated for World of Warcraft patch 12.1.7.
- **Trading down reaches further up the ladder.** If the tier just above can't pay for what you asked, trading down now uses higher tiers for the rest, one step at a time: for 100 Veteran with 30 Champion and 100 Hero, it counts your 30 Champion, trades 70 Hero for the 70 Champion you're missing, then trades 100 Champion for 100 Veteran. The tier just above always counts first, Max counts the whole chain, and Review names every tier it gives up with the amounts. Trading down is still never picked for you and still needs Vaskarn's Upgrade Practicum.

### Fixed

- A trade down that opens a pack of the tier above to pay for itself now says what it gives up, instead of "spend nothing".
- **An unconfirmed purchase can't be bought again in the same order.** If the game shows an error right after a purchase and nothing has arrived yet, the exchange now waits until it's clear whether it went through, and counts it if it did. It used to call the purchase refused and let you buy the same packs again. If you're sure the game refused it, discard the order and start again.
- **Stop now holds between a plan's steps.** If you pressed Stop, entered combat or closed Vaskarn's window during a step, the next step could still buy by itself once the packs were open. It now waits for you to press Buy Step.
- Before a plan's step starts buying, the exchange now checks that Vaskarn still offers every later trade at the price you approved. If one isn't available, it stops before spending on that step. A plan that needs a grayed-out trade, or a crest balance the game isn't reporting, is no longer offered.

## [1.0.4] - 2026-10-25

### Changed

- **Your other addons** (`/ce addons`) now lists Coby's Coinrot, sorted A to Z, with new pictures of each addon.
- **Docked to Vaskarn's window.** At Vaskarn the exchange window is now exactly as tall as his list and drawn at the same size, at any UI scale, and it follows along when another addon makes his window bigger or smaller. If his window is shorter than the exchange's pages, they shrink to fit instead of being cut off. Away from him the window has its own size again.
- Changing **Where it docks** in the settings moves an open window right away instead of on your next visit.
- Smaller wording improvements across the windows.
- Several smaller bug fixes.

### Removed

- The window's collapse button and the small tab it left beside Vaskarn's list are gone, and so is the Small tab choice under When visiting Vaskarn: the docked window takes their place. If you had picked Small tab, the full window opens instead.
- Coby's Crest Exchange no longer has a page under the game's Options > AddOns, which only held a button for the settings. Open them with `/ce settings` or the minimap's addon list.

## [1.0.3] - 2026-10-24

### Changed

- **No more crest caps.** The crest caps are gone for the rest of the season, so the window no longer plans around them, and nothing is held back, paused or left unopened for a cap any more. Each tier row keeps its full bar in the tier's color, without the cap meter's fill, the MAX mark or the season totals. It shows your balance under Held, and the crests in your unopened packs under the tier's name ("+20 in 2 packs").
- **Fewer presses.** Choosing a tier starts at one pack, with the best route already picked, so Review is the next press. Open Packs now opens your first pack with the same press. While Vaskarn's window stays open, a plan's next step buys itself as soon as the last pack of the step before opens, instead of waiting for Buy Step.
- Smaller wording improvements across the windows.

## [1.0.2] - 2026-10-13

### Changed

- Updated for World of Warcraft patch 12.1.5.

## [1.0.1] - 2026-10-11

### Added

- **Newer version notice.** When someone in your guild or group has a newer version of Coby's Crest Exchange, one line in chat says which version is out and which one you have. Your copy shares its version with them quietly, so they hear about a newer one from you too. On by default; turn it off with "Tell me when a newer version is out" in `/ce settings` (Exchange).

### Fixed

- Clicking a picture in `/ce addons` no longer shows an error.
- **A stopped plan keeps the crests it protects.** When a plan step was stopped and you chose Review Remaining, the rest could spend crests from a tier you had left unticked under Spend, below what the plan promised to keep. Review Remaining now keeps that balance, and Keep at least shows it as "(plan keeps N)".
- Characters with saved data from more than three seasons always keep the three most recent; before, an older season could be kept and the current one's reserves, unfinished exchange and plan dropped.
- After going back to an older version of the addon, a plan saved by the newer one no longer comes back and buys its next step.

## [1.0.0] - 2026-10-06

### Added

- **Ready for the crest cap lifting.** When the game stops capping a crest tier, its row keeps its color and reads "Season earned: 745/∞", its tooltip says "No season cap now", and nothing in the window limits or warns about a cap for that tier. Each tier follows what the game reports, so a cap that comes back is shown again.
- **Other addons by the same author.** `/ce addons` lists every addon Cobanyte has released, the same list in each of them: what it does, pictures you can click to see bigger, and its CurseForge link to copy into your browser. Addons you already have are marked. It only opens when you ask, and the guide's last section points to it. The list remembers its size and where you left it.
- **Reset windows.** `/ce reset windows` puts every window back to its default place and size after you confirm; your settings and data are not touched.
- **Reward packs count.** Warbound reward packs of Mistcrests (60 Veteran, 40 Champion or 20 Hero, a weekly quest's choice of reward) are counted like any other pack: plans open them when their crests are needed, and the Open packs banner offers them.

### Changed

- Plans count the packs in your bags only when they can open under the cap. A pack the cap keeps shut is named on the Get page with what frees it ("can't open until the cap rises"), and the plan works around it.
- A trade up that is short of crests says when a pack in your bags would cover it, and that Plan from lower tiers opens it first.
- **Packs open with Vaskarn's window open.** The exchange button opens a pack without asking you to close his window first.
- A plan that starts by opening packs you hold can be reviewed and started wherever you are; its first purchase waits until you talk to Vaskarn.

### Fixed

- On Get from lower tiers, the line for the packs in your bags no longer draws over a tier's Spend box.

## [0.0.3] - 2026-10-06

### Added

- Until your first exchange, the first page shows the whole flow in one line: click a tier, say how many, check the cost on Review, then buy and open the packs.
- Opening a single exchange's packs shows a progress bar ("Opened 1 of 2 packs").
- A tier at its cap shows a green check and the word MAX in a column of its own, with "Held" under the count. MAX still says when the cap usually rises.

### Changed

- Each tier on the first page is now a cap meter: the row fills in the crest's color as you earn toward the cap that limits it ("Season earned: 45/300", "Week earned: 120/300" or "Held: 120/400"), and a fainter band shows crests waiting in unopened packs. Its tooltip lists every cap that applies and what frees it.
- Cap messages tell a cap on what you hold (spend some to make room) from a weekly or season cap (wait for it to rise).
- Receipts show what you received and spent per tier as tiles with each crest's icon, plus any packs left unopened, and say how to open those.
- The "Trade up 30 for 10" lines between tiers are gone (the Get page prices every trade); a locked trade still says why in red.
- "Use every lower tier" is now "Plan from lower tiers", and "Why are trades locked?" is now "Trade requirements": it lists every trade, open or locked, and explains which gear slots hold a locked one back.
- Review explains what comes after Confirm: whether Vaskarn is needed again between steps, and how many packs open in all. A big plan shows fewer step cards at once so nothing runs under Confirm.
- When nothing can be traded up, the Get page points to each route's reason and, when one is available, how to reach a trade down; Max is greyed out when it would give nothing.
- When every route is closed, the Get page says why: locked, not seen at Vaskarn yet, or a pack this version can't buy.
- A plan stopped early is titled "Plan ended" with its goal, not as if the goal was reached.
- Paused at Vaskarn, the page says what Review remaining and Open purchased packs do. Discarding while a purchase is unconfirmed warns that the purchase may still arrive.
- **Settings:** the Cancel button is now **Undo edits**, with the same job: it drops changes you have not applied.
- Many smaller look and wording improvements across the windows.

### Fixed

- The unopened-packs note on the Get page counts the packs its Open packs button opens.
- Several smaller bug fixes.

## [0.0.2] - 2026-10-01

### Added
- Walking back to Vaskarn: you can now stop the addon from turning on the game's Enable Interact Key for you.

### Changed
- Settings redesigned in three pages (Exchange, Interact key, Window) with picture tiles.
- When visiting Vaskarn is its own setting: full window, small tab, or stay closed. Folding the window no longer changes it, and your earlier choice carries over.
- Where it docks: Prefer right, Prefer left, Automatic or Saved position.
- Use every lower tier is picked first when it works for your amount. Trade down is never picked for you.
- Opening packs you already had ends with "Packs opened" and no Spent line.
- Paused away from Vaskarn, the window says to talk to him to buy the rest.
- Copy buttons now say to press Ctrl+C.
- Get page: the routes stay grayed out until you type an amount, and amount boxes take digits only.
- Review shows each crest's icon, its balance after opening, and a tooltip.
- Locked trades list your gear slots in a table, with the item level each one needs.
- Trade labels read the same everywhere ("Trade up 30 for 10"), using the last prices seen when you're away from Vaskarn.
- The Discard this order? confirmation shows the addon's icon.
- `/ce debug` logs more about each purchase and pack opening.

### Fixed
- A finished plan's receipt totals every step, not just the last.
- "End exchange here" is grayed out while a pack is opening.
- The Get page's unopened-packs note and a plan's next-step message no longer get cut off.
- "Wait for the last pack to finish opening" no longer lingers after the pack is done.
- Before you spend no longer leaves an empty gap under Your upgrade tracks.
- A plan stops before buying a step whose price changed; discard it and plan again.
- An unrelated game error during a purchase is no longer read as Vaskarn refusing it.
- A plan review interrupted by combat or closing Vaskarn's window no longer carries into the next review.
- Use every lower tier now respects a tier's Keep at least amount, even when that tier isn't spent.
- With saved data from a newer version of the addon, nothing is bought or written until you update.
- A plan priced from your last visit says so and waits for live prices before review.

## [0.0.1] - 2026-10-01

### Added
- The exchange window: talk to Vaskarn in Silvermoon and it opens to the right of his list (or collapsed to a small tab there, if you prefer), showing all five Mistcrest tiers with your balance, the room left under the cap, and crests waiting in unopened packs.
- Trading up and down from one place: pick the tier you want, then the trade that gives it, with what it spends and gives before anything is bought.
- Plans across several tiers: "I want 60 Myth" can use your Hero and trade Champion up to Hero on the way. The ladder previews every step and balance, a Spend box per tier keeps any tier untouched, and crest packs already in your bags count: they're opened as part of the plan, and only what's still needed is bought. One button in the same place runs it all (buy the step, close Vaskarn's window, open each pack, then the next step), with a progress bar of the steps.
- The crest ladder: your tiers as tiles with their icons, the trades between them animated as you preview and run an exchange.
- Exact amounts: pick a tier and type how many crests to receive, and every way of getting them is priced for that amount with one that works picked for you; or press Max, whose tooltip says what limits it (your crests, the cap, your bags, or your reserve). An amount between packs offers the two nearest choices.
- "Keep at least" per tier, respected by Max and every exchange.
- A preview of both balances before and after the packs open, and one confirmation per exchange, with its own warning for a trade down.
- Cap protection: packs you already hold count against the cap, and a pack is only bought when all of its crests fit. Open packs soon after buying, since crests earned elsewhere use the same room.
- Your Interact key runs an exchange: it presses the exchange button (buy, close the vendor, open each pack), and when a plan needs Vaskarn again it talks to him, switching the game's Enable Interact Key setting on for that moment if it was off. Never in combat; "Use my Interact key" in the settings turns it off.
- Open next pack: one press per pack, in a button that never moves. A pack used while a vendor's window is open would be sold, so the button closes the window first and opens nothing until it's closed.
- Stopping and coming back: Stop, combat, closing Vaskarn's window or logging out pauses an exchange (closing only the exchange window lets a confirmed purchase carry on), and back at Vaskarn you see what you received, what's still in packs and what's left; nothing more is bought until you confirm again.
- Locked trades explained: the achievement a trade up needs (with the gear slots that are too low for it) or the Upgrade Practicum quest for trading down.
- "Before you spend": ranks left per upgrade track, your lowest gear item levels, and your reserves.
- `/ce` anywhere shows your crests and room, with the trades seen on your last visit.
- `/ce dump` opens a report of Vaskarn's list, your crests and the exchange in progress, selected for Ctrl+C, for bug reports.
- A feature guide (`/ce guide`, the "?" on the window, or the Guide button in the settings), shown on your first login, and an entry in the minimap's addon menu.
- What's New (`/ce changelog`): what changed in each version, shown after an update.
- Settings: Show at Vaskarn, Position (right of his list by default, or left, or where you drag it), and Reset position.
