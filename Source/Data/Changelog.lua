-------------------------------------------------------------------------------
-- Data.Changelog: the in-game changelog (Views/WhatsNew.lua, /ce changelog),
-- one entry per version, newest first. Shown after an update with every
-- version newer than the one the player last ran opened.
--
-- An entry: version (the TOC's), title (a few words), date ("2026-10-02"
-- once released; nil shows "Beta"), optional icon (default
-- CobysCrestExchange.ICON), and the lists new, changed and fixed, each a
-- line a player reads (the CHANGELOG.md style: what changed for them, no
-- internals), short enough to fit on one line: "Feature: what it does",
-- the part before the first ": " shown in blue, and {/ce} for a command in
-- gold. Keep it in step with CHANGELOG.md: /release adds the entry.
-------------------------------------------------------------------------------
CobysCrestExchange.Data = CobysCrestExchange.Data or {}

CobysCrestExchange.Data.Changelog = {
  {
    version = "1.0.5",
    title = "Deeper trade downs and safer plans",
    date = "2027-01-01",
    changed = {
      "Updated for patch 12.1.7",
      "Trading down: uses higher tiers when the one above can't pay",
      "Review: names every tier a trade down gives up, with amounts",
    },
    fixed = {
      "Unconfirmed purchase: can't be bought again in the same order",
      "Stop: the plan's next step now waits for Buy Step",
      "Plans: every later trade is checked before a step spends",
      "Plans: one that needs a grayed-out trade is no longer offered",
      "Trading down: opening a pack to pay now says what it gives up",
    },
  },
  {
    version = "1.0.4",
    title = "Docking and small fixes",
    date = "2026-10-25",
    changed = {
      "Your addons: {/ce addons} now lists Coby's Coinrot, A to Z, with new pictures",
      "Docked: as tall as Vaskarn's window and at its size, even rescaled",
      "Where it docks: moves an open window right away",
      "Small tab: gone with the collapse button; the full window opens",
      "Settings: open them with {/ce settings} (no Options > AddOns page)",
      "Smaller wording improvements",
    },
    fixed = {
      "Several smaller bug fixes",
    },
  },
  {
    version = "1.0.3",
    title = "No more crest caps, fewer presses",
    date = "2026-10-24",
    changed = {
      "Crest caps: gone, so nothing is held back or paused for a cap",
      "Tier rows: your balance under Held, and the crests in unopened packs",
      "Choosing a tier: starts at one pack with the best route picked",
      "Open Packs: opens your first pack with the same press",
      "Plans: the next step buys itself while Vaskarn's window stays open",
      "Smaller wording improvements",
    },
  },
  {
    version = "1.0.2",
    title = "Patch 12.1.5",
    date = "2026-10-13",
    changed = {
      "Updated for patch 12.1.5",
    },
  },
  {
    version = "1.0.1",
    title = "A newer version notice and safer plans",
    date = "2026-10-11",
    new = {
      "Newer version notice: a chat line when someone in your guild or group has a newer version",
    },
    fixed = {
      "{/ce} addons: clicking a picture no longer shows an error",
      "Stopped plans: Review Remaining keeps the crests the plan protects",
      "Saved data: the current season's reserves and plan are always kept",
      "An older version no longer resumes a newer version's plan",
    },
  },
  {
    version = "1.0.0",
    title = "Out of beta",
    date = "2026-10-06",
    new = {
      "Lifted caps: a tier the game stops capping keeps its color and shows what you earned this season",
      "Reward packs: Warbound Mistcrest packs count in plans and the Open packs banner",
      "{/ce} addons: every addon by Cobanyte, with CurseForge links",
      "{/ce} reset windows: every window back to its default place and size",
    },
    changed = {
      "Plans: count only packs that can open under the cap, and say what frees the rest",
      "Opening: the exchange button opens packs with Vaskarn's window open",
      "Plans that start by opening packs can be started anywhere",
      "Short trade up: says when a pack in your bags would cover it",
    },
    fixed = {
      "Plan page: the packs line no longer draws over a Spend box",
    },
  },
  {
    version = "0.0.3",
    title = "Cap meters and MAX",
    date = "2026-10-06",
    new = {
      "First page: the whole flow in one line until your first exchange",
      "Opening packs: a progress bar",
      "MAX: a green check and MAX on a tier at its cap",
    },
    changed = {
      "Cap meters: each tier fills toward its cap",
      "Receipts: tiles per tier with each crest's icon",
      "Plan from lower tiers, and Trade requirements for locked trades",
      "Review: says what comes after Confirm",
      "Get page: says why a route is closed",
      "Settings: Cancel is now Undo edits",
      "Many smaller look and wording improvements",
    },
    fixed = {
      "Unopened packs note counts what Open packs opens",
      "Several smaller bug fixes",
    },
  },
  {
    version = "0.0.2",
    title = "Settings and docking",
    date = "2026-10-01",
    new = {
      "Interact key: you can stop the addon turning on Enable Interact Key for you",
    },
    changed = {
      "Settings: three pages (Exchange, Interact key, Window) with picture tiles",
      "Show at Vaskarn: full window, small tab or stay closed, separate from folding",
      "Docking: Prefer right, Prefer left, Automatic or Saved position",
      "Get: the lowest tiers are used first when they cover your amount",
      "Opening packs you already had ends with Packs opened and no Spent line",
      "Review: each crest's icon, its balance after opening, and a tooltip",
      "Locked trades: your gear slots in a table with the item level each needs",
      "Trade labels read the same everywhere, using last seen prices away from Vaskarn",
      "Copy buttons say to press Ctrl+C",
    },
    fixed = {
      "Receipt: a finished plan totals every step, not just the last",
      "End exchange here: grayed out while a pack is opening",
      "Messages no longer cut off on the Get page and in a plan's next step",
      "Wait for the last pack: no longer lingers after the pack opens",
      "Plans stop before a step whose price changed, so you can plan again",
      "Plans priced from your last visit wait for live prices before review",
      "Keep at least: respected even by a tier that isn't spent",
      "Unrelated game errors during a purchase no longer read as Vaskarn refusing it",
      "Combat or closing Vaskarn's window mid-review no longer carries into the next one",
      "Saved data from a newer version: nothing is bought or written until you update",
    },
  },
  {
    version = "0.0.1",
    title = "A better crest exchange",
    date = "2026-10-01",
    new = {
      "Exchange window: opens to the right of Vaskarn's list in Silvermoon",
      "Collapse: shrink the window to a small tab beside his list",
      "Your tiers: balance, room under the cap, crests in unopened packs",
      "Trade up or down: pick the tier you want, then what to spend",
      "Plans: want Myth from Hero and Champion? One plan, step by step",
      "Plans: count the crest packs already in your bags",
      "One button runs a plan: buy, close the vendor, open, next step",
      "Interact key: presses that button and talks to Vaskarn",
      "Ladder: every tier as a tile, trades flowing between them as you plan",
      "Exact amounts: type how many, or Max, which says what limits it",
      "Keep at least: a reserve per tier that every exchange respects",
      "Preview: both balances before and after the packs open",
      "One confirmation per exchange, with a warning for trading down",
      "Cap protection: buys a pack only when all its crests fit",
      "Open next pack: one press per pack, safe to press quickly",
      "Stop and come back: see what's bought, open and left to buy",
      "Locked trades: what each one needs, down to the gear slot",
      "Before you spend: ranks left per upgrade track",
      "Planning: {/ce} anywhere shows your crests and room",
      "Reports: {/ce dump} shows what the addon sees, ready for Ctrl+C",
    },
  },
}
