-------------------------------------------------------------------------------
-- CobysCrestExchange Session: the one place an exchange moves forward
--
-- States: IDLE, SELECTING, REVIEWING, BUYING, WAITING_FOR_PURCHASE,
-- READY_TO_OPEN, WAITING_FOR_OPEN, WAITING_FOR_LOOT, PAUSED, COMPLETE,
-- UNCERTAIN, NEXT_STEP (a plan between steps). Only this module changes them;
-- Buyer and Opener are helpers.
--
-- Invariants
--   * One operation outstanding at a time.
--   * The approved product, quantity and budget are fixed at confirmation; a
--     larger Max later never raises them.
--   * Before every purchase: Buyer.NextChunk re-validates and sizes the
--     chunk, then the attempt is saved before one BuyMerchantItem call.
--   * Progress moves only on observed results (bag and currency deltas).
--   * A purchase settles only on proof: its crests gone and its packs in the
--     bags. The two arrive on separate game updates, sometimes seconds apart,
--     so the session re-reads every second until the purchase watchdog; a
--     half seen alone is never a verdict before then. A watchdog that expires
--     without proof goes to UNCERTAIN; nothing is ever retried automatically.
--     A purchase sent this session still settles by itself from UNCERTAIN the
--     moment proof shows up (then pauses or opens, never buys); one restored
--     after a reload waits for "Check Again", since its saved totals may be
--     stale. "Check Again" only reads: it never starts automatic opening.
--   * Stop, combat and the vendor closing pause; nothing resumes spending by
--     itself (not after combat, not after a reload). Resuming is a fresh
--     review and confirmation of what is left.
--   * The open watchdog counts a pack observed gone. Otherwise it stops
--     automatic opening and returns to READY_TO_OPEN with an open_no_effect
--     notice; another open needs a new press.
--
-- The order and its ledger, and a plan with its step index, are saved per
-- character through Store on every change; permission to spend never is.
-- Restore pauses an unfinished order, marks a pending attempt UNCERTAIN, and
-- completes an exhausted order through the normal plan advancement; a saved
-- plan without an order comes back as NEXT_STEP; buying never resumes by itself.
--
-- A plan approved this session runs on by itself between steps while Vaskarn's
-- window stays open (Task #484): when a step's last pack is open, its next
-- buy starts from a timer (the follow-up purchase chunkWithoutPress verified)
-- and is re-quoted live, refusing on any change. Away from him, in combat, or
-- for a plan restored after a reload, it waits for the player's press.
-------------------------------------------------------------------------------

local Session = {}
CobysCrestExchange.Session = Session

local Seams = CobysCrestExchange.Seams
local Seasons = CobysCrestExchange.Seasons
local Store = CobysCrestExchange.Store
local Ledger = CobysCrestExchange.Ledger
local Buyer = CobysCrestExchange.Buyer
local Opener = CobysCrestExchange.Opener
local Observer = CobysCrestExchange.Observer
local E = CobysCrestExchange.Events

local BUY_WATCHDOG = 10
local REFUSAL_WINDOW = 1.5   -- seconds after sending in which a UI error is shown beside an unproven purchase
local OPEN_WATCHDOG = 6
local BUY_REREAD = 1
local SETTLE_OPEN = 1.5
local NEXT_CHUNK_DELAY = 0.2   -- also the pause before a plan's next step buys by itself
local NEXT_AUTO_DELAY = 0.3

local ST = {
  IDLE = "IDLE", SELECTING = "SELECTING", REVIEWING = "REVIEWING", BUYING = "BUYING",
  WAITING_FOR_PURCHASE = "WAITING_FOR_PURCHASE", READY_TO_OPEN = "READY_TO_OPEN",
  WAITING_FOR_OPEN = "WAITING_FOR_OPEN", WAITING_FOR_LOOT = "WAITING_FOR_LOOT",
  PAUSED = "PAUSED", COMPLETE = "COMPLETE", UNCERTAIN = "UNCERTAIN",
  NEXT_STEP = "NEXT_STEP",   -- a plan between steps: an open step starts by itself, a buy step at Vaskarn in a live plan too, else it waits for the player's press
}

local function NewState()
  return { state = ST.IDLE, order = nil, ledger = nil, frozenQuote = nil, notice = nil, reason = nil,
    needsPress = false, advisorOnly = false, stopRequested = false, auto = false, lootPending = false,
    openBase = nil, uncertainKind = nil, liveAttempt = nil, refusal = nil, blocked = false, receipt = nil,
    plan = nil, frozenPlan = nil, livePlan = nil, planHold = false, autoStarted = false, noAutoStep = false, timers = {} }
end
local S = NewState()

-------------------------------------------------------------------------------
-- Plumbing
-------------------------------------------------------------------------------
local function Log(fmt, ...) CobysCrestExchange.Debug.Log("SESSION", fmt, ...) end

-- The order's two tiers as the game shows them now, for the debug log
-- (Cobanyte, 2026-10-01: log what each step read, not only the states):
-- "veteran 40 (0 in packs), adventurer 10 (30 in packs), 3 down-adventurer in bags"
local function Snapshot(obs, order)
  if not (order and obs and obs.tiers) then return "no reading" end
  local parts = {}
  for _, id in ipairs({ order.sourceCurrencyID or false, order.destCurrencyID or false }) do
    for key, t in pairs(obs.tiers) do
      if id and t.tier and t.tier.currencyID == id then
        local c = t.currency
        parts[#parts + 1] = string.format("%s %s (%d in packs)", key, c and c.ok and tostring(c.quantity) or "?",
          t.packedCrests or 0)
      end
    end
  end
  parts[#parts + 1] = string.format("%d %s in bags", obs.packs and obs.packs[order.key] or 0, tostring(order.key))
  return table.concat(parts, ", ")
end

local function CancelTimer(name)
  local t = S.timers[name]
  if t and t.Cancel then t:Cancel() end
  S.timers[name] = nil
end

local function CancelAllTimers()
  for name in pairs(S.timers) do CancelTimer(name) end
end

local function StartTimer(name, seconds, fn)
  CancelTimer(name)
  local generation = S
  S.timers[name] = Seams.Call("NewTimer", seconds, function()
    if S ~= generation then return end
    S.timers[name] = nil
    fn()
  end)
end

local function StatusFor(state)
  if state == ST.PAUSED then return "paused" end
  if state == ST.UNCERTAIN then return "uncertain" end
  if state == ST.COMPLETE then return "complete" end
  return "active"
end

local function Persist()
  if S.plan then Store.SavePlan(S.plan) end
  if not S.order or not S.ledger then return end
  S.ledger.status = StatusFor(S.state)
  Store.SaveOrder(S.order, S.ledger)
end

function Session.View()
  local obs = Observer.Current()
  local view = {
    state = S.state, order = S.order, ledger = S.ledger, notice = S.notice, reason = S.reason,
    needsPress = S.needsPress, advisorOnly = S.advisorOnly, auto = S.auto, stopRequested = S.stopRequested,
    receipt = S.receipt, uncertainKind = S.uncertainKind,
    plan = S.plan, frozenPlan = S.frozenPlan,
    autoNext = S.timers.next ~= nil,   -- a plan's next step about to buy by itself
  }
  if S.order then
    local bagCount = obs.packs and obs.packs[S.order.key] or 0
    local balance
    for _, t in pairs(obs.tiers or {}) do
      if t.tier.currencyID == S.order.destCurrencyID and t.currency.ok then balance = t.currency.quantity end
    end
    view.summary = Ledger.Summary(S.order, S.ledger, bagCount, balance)
    view.openQuota = Ledger.OpenQuota(S.order, S.ledger)
    local ok, why = Opener.MayOpen(S.order, S.ledger, obs, S.lootPending)
    view.canOpen = ok and S.state == ST.READY_TO_OPEN
    view.openBlockedReason = not ok and why or nil
    -- An unproven purchase: what it should change, and what changed so far
    local attempt = S.ledger and S.ledger.attempt
    if S.state == ST.UNCERTAIN and S.uncertainKind == "buy" and attempt then
      local result, dp, ds = Buyer.Classify(S.order, attempt, obs)
      view.check = { result = result, packs = attempt.packs, cost = attempt.packs * S.order.cost,
        packsSeen = result ~= "unknown" and dp or nil, spentSeen = result ~= "unknown" and ds or nil,
        live = attempt == S.liveAttempt, message = S.refusal }
    end
  end
  return view
end

-- Tests record views here instead of broadcasting them (Session._test.WithState)
local notifySpy

local function Enter(state, notice, reason)
  if S.state ~= state then Log("%s -> %s%s", S.state, state, reason and (" (" .. reason .. ")") or "") end
  S.state = state
  S.notice = notice
  S.reason = reason
  Persist()
  if notifySpy then
    notifySpy(Session.View())
  else
    CobysCrestExchange.EventBus:Fire(E.SessionChanged, Session.View())
  end
end

local function Fresh()
  return Observer.Rebuild()
end

-------------------------------------------------------------------------------
-- Endings
-------------------------------------------------------------------------------
local function StopAuto()
  S.auto = false
  CancelTimer("auto")
end

-- Any interruption of a plan (Stop, combat, Vaskarn's window closing, a pause,
-- an unproven purchase), whatever the step is doing, holds its next purchase
-- for the player's press. Its own flag, since S.stopRequested ends with the
-- order; only Buy Step or a confirmed review clears it (Task #560). Returns
-- whether a next buy was already queued.
local function HoldPlan()
  if S.plan then S.planHold = true end
  local queued = S.timers.next ~= nil
  CancelTimer("next")
  return queued
end

local StartPlanStep   -- defined with the other plan functions below

-- A plan approved this session goes on to its next buy step by itself while
-- Vaskarn's window is open and the player is out of combat, as long as a
-- purchase with no press behind it is allowed (chunkWithoutPress, and the game
-- hasn't asked for presses); StartPlanStep re-quotes it live and refuses on
-- any change from the approved terms. An interrupted plan waits (HoldPlan).
local function AutoNextStep(plan)
  if S.planHold then return Enter(ST.NEXT_STEP, nil, "stopped") end
  if S.livePlan ~= plan or S.noAutoStep or S.needsPress or S.advisorOnly or not Seasons.CAPABILITIES.chunkWithoutPress then return end
  local obs = Observer.Current()
  if obs.inCombat or not (obs.merchant and obs.merchant.isExchange) then return end
  local index = plan.index
  StartTimer("next", NEXT_CHUNK_DELAY, function()
    if S.state == ST.NEXT_STEP and S.plan == plan and plan.index == index and not S.order then StartPlanStep(true) end
  end)
end

-- A plan's running totals (saved with it): crests spent and received per
-- tier, and packs left unopened, across every step that has ended
local function AddStepTotals(plan, order, ledger)
  local t = plan.totals or { spent = {}, received = {}, unopened = 0 }
  plan.totals = t
  local season = Observer.Current().season
  local product = season and Seasons.ProductByKey(season, order.key)
  if product then
    if order.kind ~= "open_existing" then t.spent[product.from] = (t.spent[product.from] or 0) + ledger.spent end
    t.received[product.to] = (t.received[product.to] or 0) + ledger.received
  end
  t.unopened = t.unopened + Ledger.OpenQuota(order, ledger)
end

local function Complete(outcome)
  StopAuto()
  CancelAllTimers()
  local plan = S.plan
  if S.order then
    if plan then AddStepTotals(plan, S.order, S.ledger) end
    S.receipt = { order = S.order, ledger = S.ledger, outcome = outcome, plan = plan,
      unopened = plan and plan.totals.unopened or Ledger.OpenQuota(S.order, S.ledger) }
    Store.ClearOrder(plan and outcome == "done" and "step" or outcome)
  end
  S.order, S.ledger, S.frozenQuote = nil, nil, nil
  -- A plan with steps left goes on to the next one: an open step at once, a
  -- buy step by itself at Vaskarn in a live plan (AutoNextStep), else at the
  -- player's press
  if plan and outcome == "done" and plan.index < #plan.steps then
    plan.index = plan.index + 1
    Enter(ST.NEXT_STEP)
    -- Opening packs you have needs no vendor and buys nothing: it starts at
    -- once, from NEXT_STEP, the state the next_step press starts from
    if plan.steps[plan.index].kind == "open" then return StartPlanStep() end
    return AutoNextStep(plan)
  end
  if plan then
    S.plan = nil
    Store.ClearPlan()
  end
  Enter(ST.COMPLETE, nil, outcome)
end

local function Reset()
  CancelAllTimers()
  local advisorOnly = S.advisorOnly
  S = NewState()
  S.advisorOnly = advisorOnly
end

local function Pause(reason, notice)
  StopAuto()
  HoldPlan()
  CancelTimer("buy"); CancelTimer("settle")
  S.stopRequested = false
  Enter(ST.PAUSED, notice, reason)
end

-------------------------------------------------------------------------------
-- Opening
-------------------------------------------------------------------------------
local AutoStepNow

-- Nothing left to open: done, or paused while packs of the order are still to buy
local function NothingToOpen()
  if Ledger.Remaining(S.order, S.ledger) > 0 then return Pause("more_to_buy") end
  Complete("done")
end

-- `quiet`: never start automatic opening (a settled uncertain purchase)
local function ToOpening(quiet)
  if not S.order then return Enter(ST.IDLE) end
  if Ledger.OpenQuota(S.order, S.ledger) <= 0 then return NothingToOpen() end
  Enter(ST.READY_TO_OPEN)
  local obs = Observer.Current()
  if not quiet and S.order.autoOpen and Seasons.CAPABILITIES.autoOpenAfterClose and not (obs.merchant and obs.merchant.open) then
    S.auto = true
    AutoStepNow()
  end
end

local function BeginOpen()
  local obs = Observer.Current()
  S.openBase = Opener.Baseline(S.order, obs)
  Log("Opening one %s pack (%d opened, %d left to open): %s", S.order.key, S.ledger.opened or 0,
    Ledger.OpenQuota(S.order, S.ledger), Snapshot(obs, S.order))
  -- saved with the ledger (Enter persists), so a reload mid-open is uncertain, not forgotten
  S.ledger.openAttempt = { packs = S.openBase.packs, dest = S.openBase.dest }
  Enter(ST.WAITING_FOR_OPEN)
  StartTimer("open", OPEN_WATCHDOG, function() Session._OnOpenWatchdog() end)
end

AutoStepNow = function()
  if not S.auto or S.state ~= ST.READY_TO_OPEN or S.scene == "shown" then return end
  local obs = Fresh()
  local sent, why = Opener.AutoStep(S.order, S.ledger, obs)
  if sent then
    BeginOpen()
  else
    StopAuto()
    if why ~= "quota" then Enter(ST.READY_TO_OPEN, "auto_stopped", why) end
  end
end

local function ClearOpen()
  S.openBase = nil
  S.uncertainKind = nil
  if S.ledger then S.ledger.openAttempt = nil end
end

-- A pack left the bags: it counts against the order's quota whatever arrived,
-- so an open whose crests look wrong can never free a second open
local function FinishOpen(crests, notice)
  CancelTimer("open"); CancelTimer("settle")
  Ledger.RecordOpen(S.ledger, math.max(0, crests or 0))
  Log("Opened one %s pack: +%d crests (a pack gives %d)%s; %d opened, %d left to open: %s", S.order.key, crests or 0,
    S.order.yield or 0, notice and (", " .. notice) or "", S.ledger.opened or 0, Ledger.OpenQuota(S.order, S.ledger),
    Snapshot(Observer.Current(), S.order))
  ClearOpen()
  if Ledger.OpenQuota(S.order, S.ledger) <= 0 then return NothingToOpen() end
  Enter(ST.READY_TO_OPEN, notice)
  if S.auto then StartTimer("auto", NEXT_AUTO_DELAY, AutoStepNow) end
end

-- The open's outcome from the baseline: packs gone, crests gained
local function OpenDelta(obs)
  local dp, dd = Opener.Delta(S.order, S.openBase, obs)
  return dp or 0, dd or 0
end

function Session._OnOpenWatchdog()
  if S.state ~= ST.WAITING_FOR_OPEN then return end
  local obs = Fresh()
  -- the rebuild may have settled the open already (OnOpenObservation)
  if S.state ~= ST.WAITING_FOR_OPEN or not S.openBase then return end
  local dp, dd = OpenDelta(obs)
  if dp >= 1 then return FinishOpen(dd, dd ~= S.order.yield and "open_odd" or nil) end
  StopAuto()
  CancelTimer("settle")
  Log("The open had no effect after %ds: %s", OPEN_WATCHDOG, Snapshot(obs, S.order))
  ClearOpen()
  Enter(ST.READY_TO_OPEN, "open_no_effect")
end

local function OnOpenObservation(obs)
  local dp, dd = OpenDelta(obs)
  if dp == 1 and dd == S.order.yield then return FinishOpen(dd) end
  if dp >= 1 and not S.timers.settle then
    -- the pack is gone but the crests don't match yet: give them a moment
    StartTimer("settle", SETTLE_OPEN, function()
      local obs2 = Fresh()
      if S.state ~= ST.WAITING_FOR_OPEN or not S.openBase then return end
      local dp2, dd2 = OpenDelta(obs2)
      if dp2 >= 1 then
        if dd2 ~= S.order.yield then StopAuto() end
        return FinishOpen(dd2, dd2 ~= S.order.yield and "open_odd" or nil)
      end
    end)
  end
end

-------------------------------------------------------------------------------
-- Buying
-------------------------------------------------------------------------------
local Step

local function AfterPurchase(obs)
  local remaining = Ledger.Remaining(S.order, S.ledger)
  if remaining <= 0 then return ToOpening() end
  if S.stopRequested then return Pause("stopped") end
  if obs.inCombat then return Pause("combat") end
  if not (obs.merchant and obs.merchant.open and obs.merchant.isExchange) then return Pause("merchant_closed") end
  if S.needsPress or not Seasons.CAPABILITIES.chunkWithoutPress then
    S.needsPress = true
    return Enter(ST.BUYING)
  end
  Enter(ST.BUYING)
  StartTimer("step", NEXT_CHUNK_DELAY, function() if S.state == ST.BUYING then Step() end end)
end

local function Resolve(result, dp, ds, obs)
  CancelTimer("buy"); CancelTimer("settle")
  if result == "complete" then
    Ledger.ResolveBought(S.ledger, dp, ds)
    S.refusal, S.blocked = nil, false
    Log("Bought %d (%d spent), %d of %d: %s", dp, ds, S.ledger.purchased, S.order.approvedPacks, Snapshot(obs, S.order))
    return AfterPurchase(obs)
  end
  Log("Purchase %s: %d packs arrived, %d crests left: %s", result, dp or 0, ds or 0, Snapshot(obs, S.order))
  S.uncertainKind = "buy"
  HoldPlan()
  Enter(ST.UNCERTAIN, nil, "buy_" .. result)
end

function Session._OnBuyWatchdog()
  if S.state ~= ST.WAITING_FOR_PURCHASE then return end
  local obs = Fresh()
  -- the rebuild may have settled the purchase already (OnBuyObservation)
  if S.state ~= ST.WAITING_FOR_PURCHASE or not S.ledger.attempt then return end
  local result, dp, ds = Buyer.Classify(S.order, S.ledger.attempt, obs)
  if result == "complete" then return Resolve(result, dp, ds, obs) end
  -- Only a blocked call is proof that nothing was bought. An error message may
  -- be another action's and the purchase still land, so it stays unproven
  -- (Task #560): buying the rest then could buy the same packs twice.
  if result == "none" and S.blocked then
    Ledger.ResolveNotBought(S.ledger)
    -- A step that bought by itself (no press behind it) asks for a press
    -- next time, rather than giving up buying from this window
    if S.ledger.purchased == 0 and not S.autoStarted then S.advisorOnly = true else S.needsPress = true end
    -- and no later step of this session's plans buys by itself again
    if S.autoStarted then S.noAutoStep = true end
    Log("Nothing was bought: blocked")
    S.refusal, S.blocked = nil, false
    return Pause("blocked")
  end
  Resolve(result, dp, ds, obs)
end

-- Only proof settles a purchase before the watchdog. The crests leaving and
-- the packs arriving come on separate game updates, sometimes more than a
-- second apart (Cobanyte, 2026-09-30: a real purchase went uncertain when a
-- one-second re-read still saw only the crests gone), so a partial,
-- overshooting or empty reading just waits for the next one.
local function OnBuyObservation(obs)
  local attempt = S.ledger and S.ledger.attempt
  if not attempt then return end
  local result, dp, ds = Buyer.Classify(S.order, attempt, obs)
  if result == "complete" then return Resolve(result, dp, ds, obs) end
end

-- Re-read every second while a purchase is out: the late half may land
-- without another event reaching Observer
local function RereadPurchase()
  StartTimer("settle", BUY_REREAD, function()
    if S.state ~= ST.WAITING_FOR_PURCHASE or not S.ledger.attempt then return end
    Fresh()   -- OnBuyObservation settles it on proof
    if S.state == ST.WAITING_FOR_PURCHASE and S.ledger.attempt then RereadPurchase() end
  end)
end

Step = function()
  if S.state ~= ST.BUYING or not S.order or S.scene == "shown" then return end
  if S.stopRequested then return Pause("stopped") end
  local obs = Fresh()
  local chunk, why = Buyer.NextChunk(S.order, S.ledger, obs)
  if not chunk then
    if why == "done" then return ToOpening() end
    Log("Not buying more of %s: %s; %d of %d bought: %s", S.order.key, tostring(why), S.ledger.purchased or 0,
      S.order.approvedPacks or 0, Snapshot(obs, S.order))
    return Pause(why)
  end
  Ledger.BeginAttempt(S.ledger, chunk.qty, chunk.base, Seams.Call("Now"))
  -- Sent this session: its baseline is current, so later proof may settle it
  -- by itself (a restored attempt's saved totals may be stale)
  S.liveAttempt = S.ledger.attempt
  S.refusal, S.blocked = nil, false
  S.sentAt = Seams.Call("Now")
  Enter(ST.WAITING_FOR_PURCHASE)
  Log("Buying %d of %s (merchant index %d, %d crests a pack, %d still to buy): %s", chunk.qty, S.order.key, chunk.index,
    S.order.cost or 0, Ledger.Remaining(S.order, S.ledger), Snapshot(obs, S.order))
  StartTimer("buy", BUY_WATCHDOG, function() Session._OnBuyWatchdog() end)
  RereadPurchase()
  Buyer.Send(chunk.index, chunk.qty)
end

-------------------------------------------------------------------------------
-- Approval
-------------------------------------------------------------------------------
local function DestCurrency(obs, product)
  local tier = obs.season and Seasons.Tier(obs.season, product.to)
  return tier and tier.currencyID
end

local ApprovePlan   -- defined with the other plan functions below

-- The reserve a plan step's source tier keeps: the larger of the player's own
-- reserve and, for a tier the plan passes through without spending, its balance
-- at the start
local function StepReserve(step)
  local plan = S.plan
  local obs = Observer.Current()
  local tier = obs.season and Seasons.Tier(obs.season, step.from)
  local reserve = tier and Store.GetReserve(tier.currencyID) or 0
  local keep = plan and plan.keep and plan.keep[step.from]
  return math.max(reserve, keep or 0)
end

-- The plan step a paused order buys for, or nil (a plain order, an open step)
local function OrderPlanStep()
  local step = S.plan and S.order and S.order.planStep and S.plan.steps[S.order.planStep]
  return step and step.from and step or nil
end

-- A resumed plan step's quote keeps the same floor its buyer enforces
-- (Task #312); nil for anything but the paused order's own source tier
function Session.ResumeReserve(tierKey)
  local step = OrderPlanStep()
  if step and step.from == tierKey then return StepReserve(step) end
end

-- Why a trade after the current step can't go through as Vaskarn shows it now,
-- or nil: the crests this step spends would be stranded partway (Task #560).
-- Each must also be one listing the buyer could find again. Whether later
-- balances suffice isn't asked: the steps before them make those.
local function LaterStepBlocked(plan, obs)
  for i = plan.index + 1, #plan.steps do
    local step = plan.steps[i]
    if step.kind ~= "open" then
      local offer = obs.merchant.offers[step.key]
      if not offer then return "later_unavailable" end
      if offer.isPurchasable == false then return "later_purchasable" end
      if offer.costPerUnit ~= step.cost or offer.yieldPerUnit ~= step.yield then return "later_changed" end
      if offer.numAvailable and offer.numAvailable >= 0 and offer.numAvailable < step.packs then return "later_stock" end
      local index, why = CobysCrestExchange.Merchant.ResolveIndex(offer)
      if not index then return why == "missing" and "later_unavailable" or "later_" .. why end
    end
  end
end

local function Approve(fingerprint, autoOpen)
  if S.state ~= ST.REVIEWING then return end
  if S.frozenPlan then return ApprovePlan(fingerprint, autoOpen) end
  if not S.frozenQuote then return end
  local q = S.frozenQuote
  local current = CobysCrestExchange.Quote.Controller.Current()
  if fingerprint ~= q.fingerprint or not current or current.fingerprint ~= q.fingerprint then
    S.frozenQuote = nil
    return Enter(ST.SELECTING, "changed")
  end
  -- A plan step that has bought nothing yet starts here too: the later trades
  -- must still go through. One partly bought goes on, since its crests are
  -- already partly spent and the player has just confirmed the rest.
  if OrderPlanStep() and S.ledger.purchased == 0 then
    local fresh = Fresh()
    if S.state ~= ST.REVIEWING or S.frozenQuote ~= q then return end   -- the rebuild changed the terms
    local later = LaterStepBlocked(S.plan, fresh)
    if later then
      S.frozenQuote = nil
      Log("The rest of plan step %d not started: %s", S.plan.index, later)
      return Pause(later)
    end
  end
  local obs = Observer.Current()
  autoOpen = autoOpen == true and Seasons.CAPABILITIES.autoOpenAfterClose
  if S.order and S.ledger then
    Ledger.Reapprove(S.order, S.ledger, q.packs)
    S.order.autoOpen = autoOpen
    S.order.signature = q.signature
    S.order.cost = q.cost
    -- A plan step never drops the balance its plan keeps; a plain order
    -- takes the reserve it was quoted with, lower or higher
    local step = OrderPlanStep()
    S.order.reserve = step and math.max(q.reserve or 0, StepReserve(step)) or (q.reserve or 0)
  else
    S.order = Ledger.NewOrder(q, { now = Seams.Call("Time") or 0, season = obs.season and obs.season.key,
      npcID = obs.merchant and obs.merchant.npcID, destCurrencyID = DestCurrency(obs, q.product), autoOpen = autoOpen })
    S.ledger = Ledger.New(S.order)
  end
  S.frozenQuote = nil
  S.needsPress, S.stopRequested, S.autoStarted, S.planHold = false, false, false, false
  Log("Approved %s: %d packs for %d (%d a pack, keep at least %d, limited by %s): %s", S.order.key, S.order.approvedPacks,
    q.spend, S.order.cost or 0, S.order.reserve or 0, tostring(q.limiter), Snapshot(obs, S.order))
  Enter(ST.BUYING)
  Step()
end

-- An order that opens packs already in the bags (no purchase)
local function NewOpenOrder(obs, key, quota)
  local season = obs.season
  local product = season and Seasons.ProductByKey(season, key)
  if not product then return false end
  S.order = Ledger.NewOrder({ key = key, itemID = product.itemID, direction = product.kind, yield = product.yield, packs = 0 },
    { kind = "open_existing", now = Seams.Call("Time") or 0, season = season.key, destCurrencyID = DestCurrency(obs, product) })
  S.ledger = Ledger.New(S.order, quota)
  return true
end

-- Run the current step of the plan: open the packs you have, or buy (a
-- fresh quote for exactly its packs)
-- auto: started by AutoNextStep's timer, not by the player's press
StartPlanStep = function(auto)
  local plan = S.plan
  local step = plan and plan.steps[plan.index]
  if not step then return end
  local obs = Fresh()
  -- The rebuild runs observers synchronously: recheck before using anything
  if S.plan ~= plan or S.order or plan.steps[plan.index] ~= step then return end
  if step.kind == "open" then
    local count = obs.packs and obs.packs[step.key] or 0
    local quota = math.min(step.packs, count)
    if quota <= 0 or not NewOpenOrder(obs, step.key, quota) then
      -- Opened by hand already: on to the step after it
      if plan.index < #plan.steps then
        plan.index = plan.index + 1
        if plan.steps[plan.index].kind == "open" then return StartPlanStep() end
        Enter(ST.NEXT_STEP)
        return AutoNextStep(plan)
      end
      S.plan = nil
      Store.ClearPlan()
      S.receipt = { outcome = "done", plan = plan, unopened = plan.totals and plan.totals.unopened or 0 }
      return Enter(ST.COMPLETE, nil, "done")
    end
    S.order.planStep = plan.index
    S.needsPress, S.stopRequested = false, false
    Log("Plan step %d of %d: open %s x%d", plan.index, #plan.steps, step.key, quota)
    return ToOpening()
  end
  -- A Store that can't save can't record the attempt before a purchase
  if Store.IsReadOnly() then return Enter(ST.NEXT_STEP, nil, "read_only") end
  if obs.inCombat then return Enter(ST.NEXT_STEP, nil, "combat") end
  if not (obs.merchant and obs.merchant.isExchange) then return Enter(ST.NEXT_STEP, nil, "merchant_closed") end
  local q = CobysCrestExchange.Quote.Build(obs, { productKey = step.key, crests = step.packs * step.yield },
    { reserve = StepReserve(step) })
  if q.status ~= "ok" or q.planning then
    -- A step with no live offer is "unavailable", never the quote's limiter (Task #538)
    return Enter(ST.NEXT_STEP, nil, q.planning and "unavailable" or q.limiter or q.status)
  end
  -- The step buys only on the terms the player approved: a changed price,
  -- yield or pack count stops it (Discard and plan again)
  if q.cost ~= step.cost or q.yield ~= step.yield or q.packs ~= step.packs then
    Log("Plan step %d refused: %s x%s at %s for %s now, approved x%s at %s for %s", plan.index, step.key,
      tostring(q.packs), tostring(q.cost), tostring(q.yield), tostring(step.packs), tostring(step.cost), tostring(step.yield))
    return Enter(ST.NEXT_STEP, nil, "offer_changed")
  end
  local later = LaterStepBlocked(plan, obs)
  if later then
    Log("Plan step %d not started: %s", plan.index, later)
    return Enter(ST.NEXT_STEP, nil, later)
  end
  S.order = Ledger.NewOrder(q, { now = Seams.Call("Time") or 0, season = obs.season and obs.season.key,
    npcID = obs.merchant.npcID, destCurrencyID = DestCurrency(obs, q.product), autoOpen = plan.autoOpen })
  S.order.planStep = plan.index
  S.ledger = Ledger.New(S.order)
  S.needsPress, S.stopRequested, S.autoStarted = false, false, auto == true
  Log("Plan step %d of %d: %s x%d%s", plan.index, #plan.steps, step.key, step.packs, auto and " (by itself)" or "")
  Enter(ST.BUYING)
  Step()
end

local function RequestPlanReview(plan)
  if S.state ~= ST.SELECTING or S.order or type(plan) ~= "table" or plan.status ~= "ok" then return end
  local Plan = CobysCrestExchange.Plan
  local early = Plan.StartsWithOpen(plan)
  if plan.planning and not early then return end
  -- A Store that can't save (a newer build's data) can't record an attempt
  -- before a purchase, so nothing is reviewed
  if Store.IsReadOnly() then return end
  local obs = Observer.Current()
  if obs.inCombat then return end
  -- A plan that only opens your own packs buys nothing: no vendor, no buying checks
  if not Plan.OpenOnly(plan) then
    if S.advisorOnly or not Seasons.CAPABILITIES.buyFromAddon then return end
    -- A plan that starts by opening your packs is reviewed anywhere (Task #296)
    if not early and not (obs.merchant and obs.merchant.isExchange) then return end
  end
  S.frozenQuote, S.frozenPlan = nil, plan
  Enter(ST.REVIEWING)
end

-- The plan is rebuilt from its own inputs: anything that changed its steps refuses
ApprovePlan = function(fingerprint, autoOpen)
  local frozen = S.frozenPlan
  local obs = Fresh()
  -- A trade down plan is rebuilt as one (Task #557)
  local opts = { spend = frozen.opts.spend, reserves = frozen.opts.reserves, direction = frozen.opts.direction }
  local again = CobysCrestExchange.Plan.Build(obs, frozen.target, frozen.crests, opts)
  S.frozenPlan = nil
  if fingerprint ~= frozen.fingerprint or again.fingerprint ~= frozen.fingerprint then
    return Enter(ST.SELECTING, "changed")
  end
  local keep = {}
  for _, tier in ipairs(obs.season.tiers) do
    local t = obs.tiers[tier.key]
    if not frozen.opts.spend[tier.key] and t and t.currency.ok then keep[tier.key] = t.currency.quantity end
  end
  local steps = {}
  for i, s in ipairs(again.steps) do
    steps[i] = { kind = s.kind, key = s.key, from = s.from, to = s.to, packs = s.packs, cost = s.cost, yield = s.yield,
      spend = s.spend or s.packs * s.cost }
  end
  S.plan = { target = frozen.target, crests = frozen.crests, steps = steps, index = 1, keep = keep,
    autoOpen = autoOpen == true and Seasons.CAPABILITIES.autoOpenAfterClose }
  -- Never saved: a plan restored after a reload waits for the press again
  S.livePlan = S.plan
  Log("Plan approved: %d more %s in %d steps", frozen.crests, frozen.target, #steps)
  for i, st in ipairs(steps) do
    Log("  step %d: %s %s x%d (%s)", i, st.kind or "trade", tostring(st.key), st.packs or 0,
      st.kind == "open" and "opens packs you have" or string.format("spends %d %s", st.spend or 0, tostring(st.from)))
  end
  S.planHold = false
  StartPlanStep()
end

-- A review given up by an interruption drops whichever review it was, a
-- trade's or a plan's
local function AbandonReview() S.frozenQuote, S.frozenPlan = nil, nil end

local function RequestReview(q)
  if S.state ~= ST.SELECTING or type(q) ~= "table" or q.status ~= "ok" or q.planning then return end
  if Store.IsReadOnly() then return end
  local obs = Observer.Current()
  if obs.inCombat or S.advisorOnly or not Seasons.CAPABILITIES.buyFromAddon then return end
  if not (obs.merchant and obs.merchant.isExchange) then return end
  -- A plan review left behind by an interruption never answers for this one
  S.frozenQuote, S.frozenPlan = q, nil
  Enter(ST.REVIEWING)
end

-------------------------------------------------------------------------------
-- Commands from the window
-------------------------------------------------------------------------------
-- Settles an uncertain purchase or open from `obs`, on proof only. Every new
-- observation tries it for a purchase sent this session (a late purchase
-- settles by itself); `asked` is the player's Check Again, which also covers
-- a restored attempt, says when there is still no proof, and returns an
-- unproven open to ready (an open spends nothing).
local function SettleUncertain(obs, asked)
  local attempt = S.ledger and S.ledger.attempt
  if not asked and (S.uncertainKind ~= "buy" or not attempt or attempt ~= S.liveAttempt) then return end
  if S.uncertainKind == "open" then
    if S.openBase then
      local dp, dd = OpenDelta(obs)
      if dp >= 1 then return FinishOpen(dd, "checked") end
    end
    if not asked then return end
    ClearOpen()
    return Enter(ST.READY_TO_OPEN, "checked")
  end
  if not attempt then
    S.uncertainKind = nil
    return Pause("checked")
  end
  local result, dp, ds = Buyer.Classify(S.order, attempt, obs)
  if result ~= "complete" then
    -- Only proof settles a purchase: time passing is not proof it failed, and
    -- freeing the allowance could buy the same packs twice. Discard ends the order.
    if asked then return Enter(ST.UNCERTAIN, "still_unclear", S.reason) end
    return
  end
  Ledger.ResolveBought(S.ledger, dp, ds)
  S.uncertainKind = nil
  Log("Settled the uncertain purchase: %d (%d spent)%s", dp, ds, asked and ", checked" or "")
  if Ledger.Remaining(S.order, S.ledger) <= 0 then return ToOpening(true) end
  -- The rest is never bought without a fresh review
  Pause(asked and "checked" or "arrived")
end

local function Reconcile()
  local obs = Fresh()   -- may settle it already (OnObservations)
  if S.state ~= ST.UNCERTAIN then return end
  SettleUncertain(obs, true)
end

local function OpenExisting(key)
  local obs = Observer.Current()
  local count = obs.packs and obs.packs[key] or 0
  if count <= 0 or S.order then return end
  if NewOpenOrder(obs, key, count) then ToOpening() end
end

local function ReviewRemaining()
  if S.state ~= ST.PAUSED or not S.order then return end
  local remaining = Ledger.Remaining(S.order, S.ledger)
  local obs = Observer.Current()
  if remaining <= 0 or not (obs.merchant and obs.merchant.isExchange) then return end
  local product = obs.season and Seasons.ProductByKey(obs.season, S.order.key)
  if not product then return end
  Enter(ST.SELECTING)
  CobysCrestExchange.EventBus:Fire(E.SelectionChanged, { tier = product.to, productKey = S.order.key,
    crests = remaining * S.order.yield, capPacks = remaining, resume = true })
end

local COMMANDS = {
  stop = function()
    local queued = HoldPlan()
    if S.state == ST.BUYING then return Pause("stopped") end
    if S.state == ST.WAITING_FOR_PURCHASE then S.stopRequested = true; return Enter(S.state, "stopping") end
    if S.auto then StopAuto(); return Enter(S.state, "auto_stopped") end
    if queued then return Enter(S.state, nil, "stopped") end
  end,
  continue = function() if S.state == ST.BUYING and S.needsPress then Step() end end,
  leave_rest = function() if S.state == ST.READY_TO_OPEN or S.state == ST.PAUSED then Complete("left") end end,
  review_remaining = ReviewRemaining,
  open_purchased = function()
    if (S.state == ST.PAUSED or S.state == ST.COMPLETE) and S.order and Ledger.OpenQuota(S.order, S.ledger) > 0 then ToOpening() end
  end,
  discard = function()
    if S.order then Store.ClearOrder("discarded") end
    if S.plan then Store.ClearPlan() end
    Reset(); Enter(ST.IDLE)
  end,
  next_step = function()
    if S.state ~= ST.NEXT_STEP then return end
    S.planHold = false
    StartPlanStep()
  end,
  done = function()
    if S.state == ST.COMPLETE or not S.order then Reset(); Enter(ST.IDLE) end
  end,
  check_again = function() if S.state == ST.UNCERTAIN then Reconcile() end end,
  open_existing = OpenExisting,
  cancel_review = function()
    if S.state == ST.REVIEWING then S.frozenQuote, S.frozenPlan = nil, nil; Enter(ST.SELECTING) end
  end,
  back = function()
    if S.state ~= ST.SELECTING then return end
    if S.order then return Enter(ST.PAUSED, nil, "restored") end
    Enter(ST.IDLE)
  end,
}

-------------------------------------------------------------------------------
-- Event handling
-------------------------------------------------------------------------------
local function OnSelection(sel)
  if sel and sel.resume then return end
  if S.order or S.plan then return end
  if S.state == ST.IDLE or S.state == ST.COMPLETE or S.state == ST.SELECTING then
    if S.state == ST.COMPLETE then S.receipt = nil end
    if sel then Enter(ST.SELECTING) elseif S.state ~= ST.IDLE then Enter(ST.IDLE) end
  end
end

local function OnObservations(obs)
  if S.state == ST.WAITING_FOR_PURCHASE then return OnBuyObservation(obs) end
  if S.state == ST.WAITING_FOR_OPEN then return OnOpenObservation(obs) end
  if S.state == ST.UNCERTAIN then return SettleUncertain(obs, false) end
  if S.state == ST.REVIEWING and obs.inCombat then AbandonReview(); return Enter(ST.SELECTING, "changed") end
end

local function OnMerchantChanged(state)
  if state == "other" and S.auto then StopAuto() end
  if state == "closed" or state == "other" then
    if HoldPlan() then return Enter(S.state, nil, "stopped") end
    if S.state == ST.REVIEWING then AbandonReview(); return Enter(ST.SELECTING, "changed") end
    if S.state == ST.BUYING then return Pause("merchant_closed") end
    if S.state == ST.WAITING_FOR_PURCHASE then S.stopRequested = true; return end
    if S.state == ST.READY_TO_OPEN and state == "closed" and S.order and S.order.autoOpen
      and Seasons.CAPABILITIES.autoOpenAfterClose then
      S.auto = true
      return StartTimer("auto", NEXT_AUTO_DELAY, AutoStepNow)
    end
    if S.state == ST.READY_TO_OPEN then return Enter(S.state, S.notice) end
  elseif state == "exchange" then
    if S.auto then StopAuto() end
    Enter(S.state, S.notice, S.reason)
  end
end

-- What a shown Verify scene ignores: everything a press or a key could send
local SCENE_REFUSES = {
  [E.SelectionChanged] = true, [E.ReviewRequested] = true, [E.PlanReviewRequested] = true,
  [E.PurchaseApproved] = true, [E.SessionCommand] = true, [E.OpenAttempted] = true,
}

function Session:ReceiveEvent(event, a, b)
  if S.scene == "shown" and SCENE_REFUSES[event] then return end
  if event == E.ObservationsChanged then return OnObservations(a) end
  if event == E.SelectionChanged then return OnSelection(a) end
  if event == E.ReviewRequested then return RequestReview(a) end
  if event == E.PlanReviewRequested then return RequestPlanReview(a) end
  if event == E.PurchaseApproved then return Approve(a, b) end
  if event == E.SessionCommand then
    local fn = COMMANDS[a]
    if fn then fn(b) end
    return
  end
  if event == E.OpenAttempted then
    if S.state == ST.READY_TO_OPEN then BeginOpen() end
    return
  end
  if event == E.MerchantChanged then return OnMerchantChanged(a) end
  if event == E.QuoteChanged then
    if S.state == ST.REVIEWING and not S.frozenPlan and (not a or not S.frozenQuote or a.fingerprint ~= S.frozenQuote.fingerprint) then
      S.frozenQuote = nil
      Enter(ST.SELECTING, "changed")
    end
  end
end

CobysCrestExchange.EventBus:Register(Session, {
  E.ObservationsChanged, E.SelectionChanged, E.ReviewRequested, E.PlanReviewRequested, E.PurchaseApproved,
  E.SessionCommand, E.OpenAttempted, E.MerchantChanged, E.QuoteChanged,
})

-------------------------------------------------------------------------------
-- Game events forwarded by Observer
-------------------------------------------------------------------------------
local GAME_EVENTS = {
  LOOT_OPENED = true, LOOT_CLOSED = true, UI_ERROR_MESSAGE = true,
  PLAYER_REGEN_DISABLED = true, PLAYER_REGEN_ENABLED = true,
  ADDON_ACTION_BLOCKED = true, ADDON_ACTION_FORBIDDEN = true,
}

function Session.WantsGameEvent(event) return GAME_EVENTS[event] == true end

function Session.OnGameEvent(event, a, b)
  if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    if a == "CobysCrestExchange" then
      -- Only the purchase itself being blocked proves it wasn't made
      if type(b) == "string" and b:find("BuyMerchantItem", 1, true) then S.blocked = true end
      Log("%s: %s", event, tostring(b))
    end
  elseif event == "UI_ERROR_MESSAGE" then
    local message = not Seams.IsSecret(b) and b or nil
    -- Shown beside the purchase if it stays unproven; it never settles one
    local now = Seams.Call("Now")
    if S.state == ST.WAITING_FOR_PURCHASE and S.sentAt and now and now - S.sentAt <= REFUSAL_WINDOW then
      S.refusal = message
    end
    if S.state == ST.WAITING_FOR_OPEN then
      StopAuto()
      local obs = Fresh()
      -- the rebuild may have settled the open (and even the order) already
      if S.state ~= ST.WAITING_FOR_OPEN or not S.order or not S.openBase then return end
      local dp = OpenDelta(obs)
      if dp == 0 then
        CancelTimer("open"); CancelTimer("settle")
        ClearOpen()
        Enter(ST.READY_TO_OPEN, "game_message", message)
      end
    end
  elseif event == "LOOT_OPENED" then
    if S.state == ST.WAITING_FOR_OPEN and not a then
      S.lootPending = true
      CancelTimer("open")
      Enter(ST.WAITING_FOR_LOOT)
    end
  elseif event == "LOOT_CLOSED" then
    S.lootPending = false
    if S.state == ST.WAITING_FOR_LOOT then
      Enter(ST.WAITING_FOR_OPEN)
      StartTimer("open", OPEN_WATCHDOG, function() Session._OnOpenWatchdog() end)
      Observer.Invalidate()
    end
  elseif event == "PLAYER_REGEN_DISABLED" then
    StopAuto()
    if HoldPlan() then return Enter(S.state, nil, "stopped") end
    if S.state == ST.BUYING then Pause("combat")
    elseif S.state == ST.WAITING_FOR_PURCHASE then S.stopRequested = true
    elseif S.state == ST.REVIEWING then AbandonReview(); Enter(ST.SELECTING, "changed")
    else Enter(S.state, S.notice, S.reason) end
  elseif event == "PLAYER_REGEN_ENABLED" then
    Enter(S.state, S.notice, S.reason)
  end
end

-------------------------------------------------------------------------------
-- Public helpers
-------------------------------------------------------------------------------
function Session.State() return S.state end

-- While a Verify scene holds a sample session (Session._test.Hold), nothing it
-- shows may buy, open or use anything: the one button and the Interact key ask
-- this, and every action they could start is refused
function Session.SceneLocked() return S.scene ~= nil end

-- The player's own session while a scene holds a sample one (Session._test.Hold)
local heldReal

-- No exchange of the player's under way: a scene may hold a sample session.
-- During a hold it reads the player's session, not the sample (Verify
-- rechecks a scene's requires while it runs)
function Session.Idle()
  local s = heldReal or S
  return s.scene == nil and s.order == nil and s.plan == nil and next(s.timers) == nil
    and (s.state == ST.IDLE or s.state == ST.SELECTING)
end

-- The one button's next action; in a scene it is shown greyed
local RawNextAction   -- defined below
function Session.NextAction()
  local action = RawNextAction()
  if action and S.scene then action.enabled, action.reason = false, "scene" end
  return action
end

function Session.IsBusy()
  return S.state == ST.BUYING or S.state == ST.WAITING_FOR_PURCHASE or S.state == ST.WAITING_FOR_OPEN
    or S.state == ST.WAITING_FOR_LOOT
end

-- The secure Open button's gate; the button blanks its action on false
function Session.MayOpen()
  if S.scene then return false, "scene" end
  if S.state ~= ST.READY_TO_OPEN then return false, "busy" end
  return Opener.MayOpen(S.order, S.ledger, Observer.Current(), S.lootPending)
end

function Session.OpenItemID()
  return S.order and S.order.itemID
end

-- The one button's next action, from the state and what the game shows now:
--   open   READY_TO_OPEN and a pack may open (the secure item use)
--   close  READY_TO_OPEN but a vendor's window is open and CAPABILITIES.
--          openAtVendor is off (it is on, so this is not reached today): a
--          pack used there would sell, so the press closes the window and
--          opens nothing
--   buy    NEXT_STEP at Vaskarn: the press buys the plan's next step ("Buy
--          Step N of M"); an open step reads "Start Step N of M" anywhere
--   talk   NEXT_STEP away from Vaskarn: nothing to press; the label says why
--   wait   buying or opening is under way, or a plan's next step is about
--          to buy by itself (AutoNextStep)
-- nil for every other state (the page shows its own buttons there)
RawNextAction = function()
  local obs = Observer.Current()
  local st = S.state
  if st == ST.READY_TO_OPEN and S.order then
    local ok, why = Opener.MayOpen(S.order, S.ledger, obs, S.lootPending)
    if ok then return { mode = "open", label = "Open Next Pack", enabled = true } end
    if why == "merchant_open" and not obs.inCombat then
      return { mode = "close", label = "Close the Vendor's Window", enabled = true, reason = why }
    end
    return { mode = "open", label = "Open Next Pack", enabled = false, reason = why }
  end
  if st == ST.WAITING_FOR_OPEN or st == ST.WAITING_FOR_LOOT then
    return { mode = "wait", label = "Opening Pack...", enabled = false }
  end
  if st == ST.BUYING or st == ST.WAITING_FOR_PURCHASE then
    return { mode = "wait", label = "Buying...", enabled = false }
  end
  local plan = S.plan
  if st == ST.NEXT_STEP and plan and plan.steps[plan.index] then
    -- The next step is about to buy by itself (AutoNextStep)
    if S.timers.next then return { mode = "wait", label = "Buying...", enabled = false } end
    if plan.steps[plan.index].kind == "open" then
      return { mode = "buy", label = string.format("Start Step %d of %d", plan.index, #plan.steps), enabled = not obs.inCombat }
    end
    local label = string.format("Buy Step %d of %d", plan.index, #plan.steps)
    if obs.inCombat then return { mode = "buy", label = label, enabled = false, reason = "combat" } end
    if obs.merchant and obs.merchant.isExchange then return { mode = "buy", label = label, enabled = true } end
    return { mode = "talk", label = string.format("Talk to Vaskarn for Step %d", plan.index), enabled = false,
      reason = "merchant_closed" }
  end
  return nil
end

-- Whether a saved order's key, pack and crest are one product of the season
local function MatchesSeason(order)
  local season = Observer.Season()
  if not season then return true end
  local product = Seasons.ProductByKey(season, order.key)
  if not product or product.itemID ~= order.itemID then return false end
  local tier = Seasons.Tier(season, product.to)
  return order.destCurrencyID == nil or (tier ~= nil and tier.currencyID == order.destCurrencyID)
end

-- At login: bring a saved order back as PAUSED or UNCERTAIN (completed
-- through the normal plan advancement when nothing is left), or a saved plan
-- with no order as NEXT_STEP; never buying
function Session.Restore()
  S.plan = Store.GetPlan()
  local order, ledger = Store.GetOrder()
  if order and not MatchesSeason(order) then
    -- A saved order whose pack isn't the one its key names would open
    -- another pack than it counts (Task #558): it goes, and its plan with it
    Log("Dropped a saved order that doesn't match the season: %s, item %s", tostring(order.key), tostring(order.itemID))
    Store.ClearOrder("unreadable")
    Store.ClearPlan()
    S.plan, order, ledger = nil, nil, nil
  end
  if not order then
    if S.plan then Enter(ST.NEXT_STEP, nil, "restored") end
    return
  end
  S.order, S.ledger = order, ledger
  if ledger.attempt then
    S.uncertainKind = "buy"
    Enter(ST.UNCERTAIN, nil, "restored")
  elseif ledger.openAttempt then
    S.uncertainKind = "open"
    S.openBase = { packs = ledger.openAttempt.packs, dest = ledger.openAttempt.dest }
    Enter(ST.UNCERTAIN, nil, "restored_open")
  elseif Ledger.Remaining(order, ledger) <= 0 and Ledger.OpenQuota(order, ledger) <= 0 then
    Complete("done")
  else
    Enter(ST.PAUSED, nil, "restored")
  end
end

-- Tests only: helpers that swap in a fresh session state and put the real one back
Session._test = {
  -- Verify scenes: a fresh sample session, broadcast as the real one is, for
  -- the scene's lifetime. Needs a scratch Store (Fixtures.World) and the
  -- player's session idle. The scene drives it to the state it shows (the
  -- fixtures' merchant and bags answer), then calls the returned Show(): from
  -- then on every press, key and command is refused. Cleanup cancels its
  -- timers, puts the real session back and repaints.
  Hold = function(ctx)
    assert(Store._test.Swapped(), "Hold: swap in a scratch Store first (Fixtures.World)")
    assert(heldReal == nil and S.scene == nil, "Hold: a scene already holds the session")
    assert(Session.Idle(), "Hold: the player's own exchange is under way")
    local saved = S
    S = NewState()
    S.scene = "setup"
    heldReal = saved
    ctx.onCleanup(function()
      CancelAllTimers()
      S = saved
      heldReal = nil
      Enter(S.state, S.notice, S.reason)
    end)
    -- Show() locks it; the second function reads the sample state (a scene
    -- that shows a choosing page sets its state, as the Window suite does)
    return function()
      S.scene = "shown"
      Enter(S.state, S.notice, S.reason)
    end, function() return S end
  end,
  -- WithState(fn): runs fn(getState, views) on a fresh state, then puts the
  -- real one back; views collects every SessionChanged view instead of
  -- broadcasting it. The quote controller's selection and quote are put back
  -- too: a resume fired inside (Review Remaining) once left its pack cap on
  -- every later test's quotes (Task #317)
  WithState = function(fn)
    local saved, savedSpy = S, notifySpy
    local C = CobysCrestExchange.Quote.Controller
    local savedSelection, savedQuote = C.selection, C.quote
    local views = {}
    S = NewState()
    notifySpy = function(view) views[#views + 1] = view end
    local ok, err = pcall(fn, function() return S end, views)
    CancelAllTimers()
    S, notifySpy = saved, savedSpy
    C.selection, C.quote = savedSelection, savedQuote
    if not ok then error(err, 0) end
  end,
}
