-------------------------------------------------------------------------------
-- CobysCrestExchange Views.Text: shared wording for the window
--
-- Number formatting, tier colors and the sentences more than one page uses,
-- so the pages only lay things out; a page keeps its own one-off labels.
-- All wording is our own.
-------------------------------------------------------------------------------

CobysCrestExchange.Views = CobysCrestExchange.Views or {}
local Views = CobysCrestExchange.Views
local Text = {}
Views.Text = Text

local U = CobySuite_CobysCrestExchange.Utilities
local Seasons = CobysCrestExchange.Seasons

local UNKNOWN = "?"

-- Text in a color that survives colored words inside it: a nested "|r" ends the
-- whole color, so it is turned back on after each one
function Text.Tint(color, text)
  local hex = "|cFF" .. U.ColorToHex(color)
  return hex .. text:gsub("|r", "|r" .. hex) .. "|r"
end

function Text.Count(n)
  if n == nil then return UNKNOWN end
  if BreakUpLargeNumbers then return BreakUpLargeNumbers(n) end
  return tostring(n)
end

-- The review's step cards: how many of `steps` show on `cards` cards, and
-- whether Confirm may approve the plan. Every step must show: a plan with
-- more steps than cards can't be confirmed (never part of it hidden).
function Text.ReviewShown(steps, cards)
  return math.min(steps, cards), steps <= cards
end

-- How far the review's card list scrolls: the shown cards' height past the
-- height of the window onto them
function Text.ScrollMost(shown, cardHeight, viewHeight)
  return math.max(0, shown * cardHeight - viewHeight)
end

Text.Plural = U.Plural

function Text.Packs(n)
  return Text.Count(n) .. " " .. Text.Plural(n, "pack", "packs")
end

-- A balance before and after ("200 to 140")
function Text.Change(before, after)
  return Text.Count(before) .. " to " .. Text.Count(after)
end

-- Tier colors follow the item quality colors of the tracks
function Text.TierColor(season, tierKey)
  local tier = season and Seasons.Tier(season, tierKey)
  return U.QualityHex(tier and tier.quality)
end

function Text.TierLabel(season, tierKey)
  local tier = season and Seasons.Tier(season, tierKey)
  return tier and tier.label or tostring(tierKey)
end

function Text.Tier(season, tierKey, suffix)
  local label = Text.TierLabel(season, tierKey) .. (suffix or "")
  return U.WrapColor(Text.TierColor(season, tierKey), label)
end

function Text.Crests(season, tierKey, n)
  return Text.Count(n) .. " " .. Text.Tier(season, tierKey)
end

function Text.Currency(season, tierKey)
  return Text.Tier(season, tierKey, " " .. (season and season.label or "crests"))
end

local LIMITER = {
  purchasable = "Vaskarn lists this trade but won't sell it right now (it is grayed out in his window).",
  reserve = "The amount you chose to keep.",
  balance = "The crests you have to spend.",
  stock = "The vendor's stock.",
  bags = "Space in your bags for the packs.",
  resume = "What's left of the order you stopped.",
}
function Text.Limiter(key) return LIMITER[key] or "" end

function Text.Date(t)
  if not t or t == 0 then return UNKNOWN end
  return date("%b %d", t)
end

local SLOT_LABELS = {
  Head = "Head", Neck = "Neck", Shoulder = "Shoulders", Cloak = "Back", Chest = "Chest", Wrist = "Wrists",
  Hand = "Hands", Waist = "Waist", Legs = "Legs", Feet = "Feet", Finger = "Rings (both)",
  Trinket = "Trinkets (both)", Twohand = "Two-hand weapon", MainhandWeapon = "Main hand",
  OnehandWeapon = "One-hand weapon", OnehandWeaponSecond = "Second one-hand", Offhand = "Off hand",
}
function Text.Slot(name) return SLOT_LABELS[name] or name end

-- Session notices and pause reasons
local NOTICE = {
  changed = "Something changed. Review the exchange again.",
  stopping = "Stopping after the purchase in progress.",
  auto_stopped = "Opening stopped. Press Open Next Pack to continue.",
  open_no_effect = "That press didn't open a pack.",
  checked = "Checked.",
  still_unclear = "Checked again: the purchase is still unconfirmed.",
  open_odd = "A pack opened but its crests don't add up yet; it counts as opened.",
}
function Text.Notice(key, extra)
  if key == "game_message" then return extra or "The game refused that." end
  return NOTICE[key]
end

local PAUSE = {
  stopped = "Stopped.",
  combat = "Exchanges pause during combat.",
  merchant_closed = "Vaskarn's window closed.",
  other_vendor = "This isn't the vendor the order started at.",
  offer_missing = "Vaskarn isn't showing this trade right now. Check his merchant filter.",
  offer_changed = "The trade changed since you reviewed it.",
  offer_ambiguous = "Vaskarn lists this pack more than once, so nothing was bought.",
  unknown_balance = "The game isn't reporting your crest balance.",
  balance = "Not enough crests left for another pack.",
  bags = "Your bags are full.",
  stock = "The vendor is out of stock.",
  blocked = "The game didn't allow buying from this window. Buy from Vaskarn's own list instead.",
  restored = "You stopped in the middle of this exchange.",
  more_to_buy = "The packs bought so far are open. The rest of this exchange is still to buy.",
  checked = "Checked.",
  arrived = "The last purchase showed up and is counted. Review the rest to keep buying.",
}
function Text.Pause(reason)
  if type(reason) == "string" and reason:find("^later_") then return Text.StepBlocked(reason) end
  return PAUSE[reason] or reason
end

-------------------------------------------------------------------------------
-- An unproven purchase or open (the Progress page's "uncertain" mode): what
-- happened, what to look for, and what each button does
-------------------------------------------------------------------------------
local function ButtonName(name) return U.WrapColor(U.Colors.TEXT_GOLD, name) end

local BUTTON_LINES = {
  ButtonName("Check Again") .. ": looks once more; it never buys anything.",
  ButtonName("Discard Order") .. ": ends this exchange; what you have stays yours.",
  ButtonName("Copy Details") .. ": a report, selected for Ctrl+C, to share if something looks wrong.",
}

local function WithButtons(lines)
  lines[#lines + 1] = ""
  for _, line in ipairs(BUTTON_LINES) do lines[#lines + 1] = line end
  return table.concat(lines, "\n")
end

-- check = Session.View().check: { result, packs, cost, packsSeen, spentSeen,
-- live, message (a game error right after it was sent) }; packsSeen and spentSeen are the changes since the purchase was sent
-- (either may be negative: something else changed them), nil when unread
local CHECK_LEAD = {
  -- a restored attempt stays uncertain until Check Again, even when it matches
  complete = "Your crest and pack changes match what this purchase should change.",
  none = "Your crests and packs haven't changed since the purchase was sent.",
  overshoot = "Your crests or packs changed by more than the purchase explains; something else may have changed them at the same moment.",
  unknown = "The game isn't reporting your crests or bags right now, so the purchase can't be checked.",
}

local function Lead(check)
  if check.result ~= "partial" then return CHECK_LEAD[check.result] or CHECK_LEAD.none end
  if check.spentSeen == check.cost and check.packsSeen < check.packs then
    return check.packs == 1 and "Your crests dropped by the purchase's price, but its pack isn't in your bags yet."
      or "Your crests dropped by the purchase's price, but not all of its packs are in your bags yet."
  end
  if check.packsSeen == check.packs and check.spentSeen < check.cost then
    return "The purchase's " .. Text.Plural(check.packs, "pack is", "packs are")
      .. " in your bags, but your crests haven't dropped by its full price yet."
  end
  return "Your crests and packs have changed, but not by exactly what the purchase should change."
end

-- "30 fewer", "no change", "15 more"; nil reads as "can't read"
local function Change(n, up, down)
  if n == nil then return "can't read" end
  if n == 0 then return "no change" end
  return Text.Count(math.abs(n)) .. " " .. (n > 0 and up or down)
end

-- The four rows: the purchase, and what has changed since it was sent
function Text.UncertainRows(season, product, check, ledger, order)
  return {
    { "Last purchase", Text.Packs(check.packs) .. " for " .. Text.Crests(season, product.from, check.cost) },
    { Text.TierLabel(season, product.from) .. " crests since",
      Change(check.spentSeen, "fewer", "more") .. " (expected " .. Text.Count(check.cost) .. " fewer)" },
    { Text.TierLabel(season, product.to) .. " packs since",
      Change(check.packsSeen, "more", "fewer") .. " (expected " .. Text.Count(check.packs) .. " more)" },
    { "This exchange", string.format("%s of %s confirmed", Text.Count(ledger.purchased), Text.Packs(order.approvedPacks)) },
  }
end

function Text.UncertainMessage(check, reason, notice)
  local lines = {}
  if notice then lines[#lines + 1] = notice end
  local lead = Lead(check)
  if reason == "restored" then lead = "You logged out or reloaded while a purchase was on its way. " .. lead end
  lines[#lines + 1] = lead
  if check.message then
    lines[#lines + 1] = "The game said: \"" .. check.message .. "\""
      .. (check.result == "none" and " If you're sure that was about this purchase, discard the order and start again." or "")
  end
  lines[#lines + 1] = check.live
    and "It may still have gone through. Nothing more is bought until it's confirmed, and this page moves on by itself when it is."
    or "It may still have gone through. Nothing more is bought until it's confirmed: compare the rows above with your bags, then press Check Again."
  return WithButtons(lines)
end

function Text.UncertainOpenMessage(notice)
  local lines = {}
  if notice then lines[#lines + 1] = notice end
  lines[#lines + 1] = "You logged out or reloaded while a pack was opening, so it isn't known whether it opened."
  lines[#lines + 1] = "Check Again looks: a pack gone from your bags counts as opened; if none is gone, you go back to opening."
  return WithButtons(lines)
end

-- An uncertain purchase with nothing left to compare (Check Again pauses it)
function Text.UncertainPlainMessage(notice)
  local lines = {}
  if notice then lines[#lines + 1] = notice end
  lines[#lines + 1] = "The last purchase can't be compared any more. Press Check Again to move on."
  return WithButtons(lines)
end

local OPEN_BLOCK = {
  combat = "Leave combat to open packs.",
  merchant_open = "Close the vendor's window to open packs.",
  quota = "All packs from this exchange are open.",
  loot = "Collect the contents in the loot window first.",
  no_pack = "No pack from this exchange is in your bags.",
  locked = "That pack is busy. Try again in a moment.",
  busy = "Wait for the last pack to finish opening.",
  no_order = "Nothing to open.",
}
function Text.OpenBlock(reason) return OPEN_BLOCK[reason] or "" end

-- The caption under a tile's count: the balance you hold, set apart from the
-- crests still in unopened packs in the line beside it
Text.HELD_CAPTION = "Held"

-- A plan that starts by opening your packs, away from Vaskarn: the opening
-- can start where you stand, the purchases wait for him (Task #538)
Text.EARLY_PLAN_AWAY = "The opening can start here; the purchases wait until you visit Vaskarn."

-- "your Hero pack" / "your 2 Hero packs"
local function YourPacks(season, tierKey, n)
  if n == 1 then return "your " .. Text.Tier(season, tierKey) .. " pack" end
  return string.format("your %s %s packs", Text.Count(n), Text.Tier(season, tierKey))
end

-- A trade short of crests whose source tier holds unopened packs (Task #292):
-- a trade never opens them, so say whether opening them first would pay for
-- it (the plan does that). nil when the source tier holds no packs.
local function ShortWithPacks(season, q, base)
  local sp = q.sourcePacks
  if not (sp and sp.packs > 0) then return nil end
  local name = Text.Tier(season, q.sourceTier)
  local after = math.max(0, (q.sourceBefore or 0) - (q.reserve or 0)) + sp.crests
  if after >= q.cost then
    local plan = q.direction == "up" and (Seasons.TierIndex(season, q.destTier) or 0) >= 3
    return string.format("Not enough %s until %s %s (+%s): %s", name, YourPacks(season, q.sourceTier, sp.packs),
      Text.Plural(sp.packs, "opens", "open"), Text.Count(sp.crests),
      string.format(plan and "Plan from lower tiers opens %s first" or "open %s first from the first page",
        Text.Plural(sp.packs, "it", "them")))
  end
  return string.format("%s, even with %s from %s", base, Text.Count(sp.crests), YourPacks(season, q.sourceTier, sp.packs))
end

-- Why a trade can give nothing right now, short enough for its route's line
function Text.WhyNone(season, q)
  if (q.limiter == "balance" or q.limiter == "reserve") and q.sourceBefore then
    local keep = q.limiter == "reserve" and (" after keeping " .. Text.Count(q.reserve)) or ""
    local base = string.format("Not enough %s: you have %s, a pack costs %s%s", Text.Tier(season, q.sourceTier),
      Text.Count(q.sourceBefore), Text.Count(q.cost), keep)
    return ShortWithPacks(season, q, base) or base
  end
  if q.limiter == "bags" then return "No free bag space for the pack" end
  if q.limiter == "stock" then return "Vaskarn is out of these packs" end
  return Text.Limiter(q.limiter or "")
end

-- Why a plan can't make more: the reason and the tier it happened in
local PLAN_LIMITER = {
  balance = "not enough spendable crests in the lower tiers",
  unavailable = "Vaskarn isn't offering the trade into %s",
  purchasable = "Vaskarn isn't selling the trade into %s (it is grayed out in his window)",
  unknown_balance = "the game isn't reporting your %s crests right now",
  stock = "Vaskarn is out of %s packs",
  bags = "no bag space for the %s packs",
}
-- away: not at Vaskarn, where a trade not seen yet is unknown rather than missing
function Text.PlanLimiter(plan, season, away)
  local text = PLAN_LIMITER[plan.limiter or ""] or "nothing more fits"
  -- A trade down plan spends the tiers above (Task #557)
  if plan.down and plan.limiter == "balance" then text = "not enough spendable crests in the higher tiers" end
  if away and plan.limiter == "unavailable" then
    text = "this character hasn't seen the trade into %s at Vaskarn yet"
  end
  if text:find("%%s") then text = text:format(plan.limitTier and Text.Tier(season, plan.limitTier) or "that tier") end
  return text .. "."
end

-- The one button while the plan waits for Vaskarn, with the player's Interact
-- key; targeted: the key reaches him only once he is targeted (Enable
-- Interact Key is off and the addon may not turn it on)
function Text.TalkKey(name, targeted)
  if targeted then return string.format("Target Vaskarn, then press %s", name) end
  return string.format("Talk to Vaskarn: press %s", name)
end

-- One plan step in words: a trade, or the packs you already have opened
function Text.StepWords(season, step)
  if step.kind == "open" then
    return string.format("open your %s (%s)", Text.Packs(step.packs), Text.Crests(season, step.to, step.packs * step.yield))
  end
  return string.format("%s to %s", Text.Crests(season, step.from, step.spend or step.packs * step.cost),
    Text.Crests(season, step.to, step.packs * step.yield))
end

-- Why the next step of a plan couldn't start
function Text.StepBlocked(reason)
  local map = {
    merchant_closed = "Talk to Vaskarn to buy the next step.",
    offer_changed = "Vaskarn's price for the next step changed since you approved the plan, so nothing more is bought. Discard the order and plan again.",
    combat = "Leave combat to buy the next step.",
    stopped = "Stopped before the next step. Press the button to buy it.",
    balance = "Not enough crests for the next step: you may have spent some since the plan started.",
    reserve = "Your reserve leaves too few crests for the next step.",
    purchasable = "Vaskarn lists the next step's pack but won't sell it right now (grayed out in his window).",
    unavailable = "Vaskarn isn't offering the next step's trade right now.",
    bags = "Free some bag space for the next step's packs.",
    stock = "Vaskarn is out of the next step's packs.",
    unknown_balance = "The game isn't reporting your crests right now, so the next step can't be bought.",
    later_unavailable = "Vaskarn isn't offering the trade for a later step right now, so this step would leave you partway. Nothing more is bought.",
    later_purchasable = "Vaskarn won't sell the trade for a later step right now (grayed out in his window), so this step would leave you partway. Nothing more is bought.",
    later_changed = "Vaskarn's price for a later step changed since you approved the plan, so nothing more is bought. Discard the order and plan again.",
    later_ambiguous = "Vaskarn lists the pack for a later step more than once, so this step could leave you partway. Nothing more is bought.",
    later_stock = "Vaskarn doesn't have enough packs for a later step, so this step would leave you partway. Nothing more is bought.",
    read_only = "Your saved exchange data is from a newer version of the addon and can't be updated, so nothing is bought.",
  }
  return map[reason] or "The next step can't start right now."
end

-- A trade down in words: what you give up, for what, one for one, for good.
-- noRefund leaves out the refund sentence (Review says it in its banner)
function Text.DownWarning(season, from, to, spend, receive, noRefund)
  return string.format("Trading down: spend %s to receive %s, a lower tier.%s",
    Text.Crests(season, from, spend), Text.Crests(season, to, receive), noRefund and "" or " It can't be refunded.")
end

-- A trade down plan in words (Task #557): every tier it spends from your
-- balances with the amount, the nearest first, for what it gives
function Text.DownPlanWarning(season, plan, noRefund)
  local parts = {}
  local index = Seasons.TierIndex(season, plan.target) or 0
  for i = index + 1, #season.tiers do
    local key = season.tiers[i].key
    local n = plan.givenUp and plan.givenUp[key]
    if n and n > 0 then parts[#parts + 1] = Text.Crests(season, key, n) end
  end
  local spent = #parts > 1 and (table.concat(parts, ", ", 1, #parts - 1) .. " and " .. parts[#parts]) or (parts[1] or "nothing")
  return string.format("Trading down: spend %s to receive %s, a lower tier.%s", spent,
    Text.Crests(season, plan.target, plan.gives or plan.crests), noRefund and "" or " It can't be refunded.")
end

-- The same before an amount is set
function Text.DownGeneric(season, from)
  return string.format("Trading down gives up %s, a higher tier, one for one, and can't be refunded.", Text.Tier(season, from))
end

function Text.Direction(q, season)
  if q.direction == "down" then
    if (q.packs or 0) > 0 then return Text.DownWarning(season, q.sourceTier, q.destTier, q.spend, q.crests) end
    return Text.DownGeneric(season, q.sourceTier)
  end
end
