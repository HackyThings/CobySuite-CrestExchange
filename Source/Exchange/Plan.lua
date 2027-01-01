-------------------------------------------------------------------------------
-- CobysCrestExchange Plan: "I want X more of a tier" across several tiers
--
-- Plan.Build(obs, targetKey, crests, opts) works out a chain of trade-ups
-- that ends in the target tier. It uses the tier just below first, and when
-- that is short, makes up the difference by trading up from the tier below
-- it, and so on down the ladder. Each step is a whole number of packs, so a
-- lower step can leave a few crests over; the preview says so.
--
--   opts = { spend = { [tierKey] = true }   tiers whose existing crests may
--                                            be spent (others are passed
--                                            through: crests made there are
--                                            used, the balance is kept)
--            reserves = { [currencyID] = n },
--            direction = "down" or nil }         a trade down plan (below)
--
-- Every step must be offered (live at the vendor, or last seen there when
-- planning) and not grayed out (the game grays a trade it won't make, never
-- one you only lack the crests for; Task #560), in stock and fit the bags;
-- the crests have no cap (Task #297).
-- Max is the largest target that passes, with what stopped it named.
--
-- Packs already in the bags count (Cobanyte, 2026-09-30): the target tier's
-- unopened packs reduce what is bought, and the packs of a tier the plan may
-- spend add to that tier's crests. Each becomes an open step,
--   { kind = "open", key, itemID, to, packs, yield, cost = 0, spend = 0 }
-- placed just before the trade that spends those crests (the target's last).
-- An open step needs no vendor and buys nothing. Every kind of pack counts,
-- reward packs too (Task #292), smallest first, each with its own yield.
--
-- Steps come out in the order they run: the lowest trade first. Session
-- runs them one after another: buy, open every pack, then the next step.
--
-- A trade down plan (opts.direction = "down", Task #557) is the same walk the
-- other way: the tier just above pays first, and when its balance (with its
-- own packs opened) is short, the tier above that trades down the rest, and
-- so on up the ladder, each step a whole number of packs. Its steps run
-- highest first (Myth to Hero before Hero to Champion). The target's own
-- packs are not part of it: a trade down never opens what you asked for.
-- Nothing chooses it for you (ChooseRoute).
-------------------------------------------------------------------------------

local Plan = {}
CobysCrestExchange.Plan = Plan

local Seasons = CobysCrestExchange.Seasons
local MAX_PACKS = 500

-- The live offer at the vendor, else the last one seen there
local function Offer(obs, key)
  local m = obs.merchant
  local live = m and m.isExchange and m.offers and m.offers[key]
  if live then return live, false end
  for _, entry in ipairs(obs.lastSeen and obs.lastSeen.list or {}) do
    if entry.key == key then
      return { key = entry.key, itemID = entry.itemID, sourceCurrencyID = entry.sourceCurrencyID,
        costPerUnit = entry.costPerUnit, yieldPerUnit = entry.yieldPerUnit, signature = "seen", numAvailable = -1,
        isPurchasable = not entry.grayed }, true
    end
  end
end

local function Into(season, tierKey, kind)
  for _, product in ipairs(season.products) do
    if product.kind == kind and product.to == tierKey then return product end
  end
end

local function UpInto(season, tierKey) return Into(season, tierKey, "up") end

-- The unopened packs in the bags that give a tier's crests, smallest first
local function Held(obs, season, tierKey)
  local list = {}
  for _, product in ipairs(Seasons.PacksInto(season, tierKey)) do
    local count = obs.packs and obs.packs[product.key] or 0
    if count > 0 then
      local yield = product.yield or 10
      list[#list + 1] = { key = product.key, itemID = product.itemID, count = count, yield = yield }
    end
  end
  return list
end

-- Open steps for `need` crests from held packs: smallest first, each whole.
-- A pack can give more than is needed; the rest stays in the balance.
local function OpenSteps(held, need, tierKey)
  local steps, got = {}, 0
  for _, h in ipairs(held) do
    if got >= need then break end
    local n = math.min(h.count, math.ceil((need - got) / h.yield))
    steps[#steps + 1] = { kind = "open", key = h.key, itemID = h.itemID, to = tierKey, packs = n, yield = h.yield,
      cost = 0, spend = 0 }
    got = got + n * h.yield
  end
  return steps, got
end

-- What may be spent from a tier's existing balance
local function Spendable(obs, tier, opts)
  if not (opts.spend and opts.spend[tier.key]) then return 0 end
  local t = obs.tiers[tier.key]
  if not (t and t.currency.ok) then return 0 end
  local reserve = opts.reserves and opts.reserves[tier.currencyID] or 0
  return math.max(0, t.currency.quantity - reserve)
end

-- What a tier's reserve is short by: crests opened there fill this first
local function Deficit(obs, tier, opts)
  local t = obs.tiers[tier.key]
  if not (t and t.currency.ok) then return 0 end
  local reserve = opts.reserves and opts.reserves[tier.currencyID] or 0
  return math.max(0, reserve - t.currency.quantity)
end

-- What a step's source tier gives toward `req`: its spendable balance and,
-- when that is short, its own packs, opened first (put in front of the
-- step); what they give fills the tier's reserve before it can be spent. A
-- tier passed through (not spent) is still held to its reserve when the step
-- runs, so what the reserve lacks is made too. Returns what is available and
-- what the tier's reserve still lacks; nil when the game isn't reporting the
-- balance, since neither can be known then (Task #560).
local function SourceFor(obs, season, steps, fromTier, req, opts)
  local t = obs.tiers[fromTier.key]
  if not (t and t.currency.ok) then return nil end
  local avail = Spendable(obs, fromTier, opts)
  if avail >= req then return avail, 0 end
  local deficit = Deficit(obs, fromTier, opts)
  if not (opts.spend and opts.spend[fromTier.key]) then return avail, deficit end
  local more, got = OpenSteps(Held(obs, season, fromTier.key), req - avail + deficit, fromTier.key)
  for i = #more, 1, -1 do table.insert(steps, 1, more[i]) end
  return avail + math.max(0, got - deficit), math.max(0, deficit - got)
end

-- The chain for `packs` packs of the target: steps (lowest first) or nil and why
function Plan.Chain(obs, season, targetIndex, packs, opts)
  local steps, planning = {}, false
  local needCrests
  -- The target's own packs come first off what is bought; they open last
  local top = season.tiers[targetIndex]
  local topProduct = UpInto(season, top.key)
  local topOffer = topProduct and Offer(obs, topProduct.key)
  local topYield = topOffer and topOffer.yieldPerUnit or (topProduct and topProduct.yield) or 10
  local opens, fromHeld = OpenSteps(Held(obs, season, top.key), packs * topYield, top.key)
  packs = math.max(0, packs - math.floor(fromHeld / topYield))
  if packs == 0 then return opens, nil, nil, false end
  for k = targetIndex, 2, -1 do
    local toTier, fromTier = season.tiers[k], season.tiers[k - 1]
    local product = UpInto(season, toTier.key)
    -- Both returns: "product and Offer(...)" would keep only the first, and
    -- seen (an offer from the last visit) would never mark the plan
    local offer, seen
    if product then offer, seen = Offer(obs, product.key) end
    if not offer then return nil, "unavailable", toTier.key end
    if offer.isPurchasable == false then return nil, "purchasable", toTier.key end
    planning = planning or seen
    local yield, cost = offer.yieldPerUnit, offer.costPerUnit
    local n = (k == targetIndex) and packs or math.ceil(needCrests / yield)
    if offer.numAvailable and offer.numAvailable >= 0 and n > offer.numAvailable then return nil, "stock", toTier.key end
    -- Each step's packs are bought when it starts, so each must fit the bags on its own
    local space = obs.packSpace and obs.packSpace[product.key]
    if space and n > space then return nil, "bags", toTier.key end
    table.insert(steps, 1, { key = product.key, from = fromTier.key, to = toTier.key, packs = n, cost = cost,
      yield = yield, spend = n * cost, itemID = offer.itemID, signature = offer.signature })
    local req = n * cost
    local avail, short = SourceFor(obs, season, steps, fromTier, req, opts)
    if not avail then return nil, "unknown_balance", fromTier.key end
    if avail >= req then
      for _, o in ipairs(opens) do steps[#steps + 1] = o end
      return steps, nil, nil, planning
    end
    if k - 1 < 2 then return nil, "balance", fromTier.key end
    needCrests = req - avail + short
  end
  return nil, "balance"
end

-- The trade down chain for `packs` packs of the target (Task #557): the tier
-- just above pays first, each tier above that only for the rest. Steps come
-- highest first, the order they run, or nil and why
function Plan.ChainDown(obs, season, targetIndex, packs, opts)
  local steps, planning = {}, false
  local needCrests
  for k = targetIndex, #season.tiers - 1 do
    local toTier, fromTier = season.tiers[k], season.tiers[k + 1]
    local product = Into(season, toTier.key, "down")
    local offer, seen
    if product then offer, seen = Offer(obs, product.key) end
    if not offer then return nil, "unavailable", toTier.key end
    if offer.isPurchasable == false then return nil, "purchasable", toTier.key end
    planning = planning or seen
    local yield, cost = offer.yieldPerUnit, offer.costPerUnit
    local n = (k == targetIndex) and packs or math.ceil(needCrests / yield)
    if offer.numAvailable and offer.numAvailable >= 0 and n > offer.numAvailable then return nil, "stock", toTier.key end
    local space = obs.packSpace and obs.packSpace[product.key]
    if space and n > space then return nil, "bags", toTier.key end
    -- A higher trade runs first, so it goes in front of the ones below it
    table.insert(steps, 1, { key = product.key, from = fromTier.key, to = toTier.key, packs = n, cost = cost,
      yield = yield, spend = n * cost, itemID = offer.itemID, signature = offer.signature })
    local req = n * cost
    local avail, short = SourceFor(obs, season, steps, fromTier, req, opts)
    if not avail then return nil, "unknown_balance", fromTier.key end
    if avail >= req then return steps, nil, nil, planning end
    if k + 1 >= #season.tiers then return nil, "balance", fromTier.key end
    needCrests = req - avail + short
  end
  return nil, "balance"
end

local function Totals(obs, season, steps)
  local before, after = {}, {}
  for _, tier in ipairs(season.tiers) do
    local t = obs.tiers[tier.key]
    before[tier.key] = t and t.currency.ok and t.currency.quantity or nil
    after[tier.key] = before[tier.key]
  end
  local spend = {}
  for _, step in ipairs(steps) do
    if step.from and after[step.from] then after[step.from] = after[step.from] - step.spend end
    if after[step.to] then after[step.to] = after[step.to] + step.packs * step.yield end
  end
  for key, value in pairs(before) do
    if after[key] and after[key] < value then spend[key] = value - after[key] end
  end
  return before, after, spend
end

-- What a plan gives up from each tier: its trades' spend there less what its
-- trades made there. Unlike spendBy (the net fall in a balance), crests from
-- a pack opened on the way count, so a trade down paid for by a held pack
-- still names what it gives up (Task #558); crests one step makes for the
-- next don't count twice.
local function GivenUp(steps)
  local given = {}
  for _, step in ipairs(steps) do
    if step.kind ~= "open" and step.from then
      given[step.from] = (given[step.from] or 0) + step.spend
      given[step.to] = (given[step.to] or 0) - step.packs * step.yield
    end
  end
  for key, n in pairs(given) do
    if n <= 0 then given[key] = nil end
  end
  return given
end

local function ChainFor(opts)
  return opts.direction == "down" and Plan.ChainDown or Plan.Chain
end

local function MaxPacks(obs, season, index, opts)
  local best, why, where = 0, nil, nil
  local chain = ChainFor(opts)
  for p = 1, MAX_PACKS do
    local steps, reason, tierKey = chain(obs, season, index, p, opts)
    if not steps then why, where = reason, tierKey; break end
    best = p
  end
  return best, why, where
end

-- The full preview for "receive `crests` more of targetKey"; with
-- opts.direction "down", a trade down from the tiers above (Task #557)
function Plan.Build(obs, targetKey, crests, opts)
  opts = opts or {}
  local season = obs and obs.season
  if not season then return { status = "none" } end
  local index = Seasons.TierIndex(season, targetKey)
  local down = opts.direction == "down"
  if not index or (down and index >= #season.tiers) or (not down and index < 3) then return { status = "none" } end
  local top = Into(season, targetKey, down and "down" or "up")
  local topOffer = top and Offer(obs, top.key)
  local yield = topOffer and topOffer.yieldPerUnit or (top and top.yield) or 10
  local maxPacks, limiter, limitTier = MaxPacks(obs, season, index, opts)
  local plan = { target = targetKey, yield = yield, maxPacks = maxPacks, maxCrests = maxPacks * yield,
    limiter = limiter, limitTier = limitTier, crests = crests, steps = {}, opts = opts, down = down or nil }
  if crests == nil then plan.status = "empty"; return plan end
  if type(crests) ~= "number" or crests <= 0 or crests ~= math.floor(crests) then plan.status = "invalid"; return plan end
  if crests % yield ~= 0 then
    local down, up = math.floor(crests / yield) * yield, math.ceil(crests / yield) * yield
    plan.status = "rounding"
    plan.rounding = { down = down > 0 and down or nil, up = (up / yield <= maxPacks) and up or nil }
    return plan
  end
  local packs = crests / yield
  local steps, why, whereTier, planning = ChainFor(opts)(obs, season, index, packs, opts)
  if not steps then
    plan.status, plan.limiter, plan.limitTier = "too_many", why, whereTier
    return plan
  end
  plan.status, plan.steps, plan.planning = "ok", steps, planning
  plan.before, plan.after, plan.spendBy = Totals(obs, season, steps)
  plan.givenUp = GivenUp(steps)
  -- What the target really gains: a pack opened whole can give more than asked
  local b, a = plan.before[targetKey], plan.after[targetKey]
  plan.gives = (b and a) and (a - b) or crests
  local parts = { targetKey, crests }
  for _, s in ipairs(steps) do
    parts[#parts + 1] = (s.kind == "open" and "open:" or "") .. s.key .. "x" .. s.packs .. "@" .. s.cost .. ":" .. tostring(s.signature)
  end
  plan.fingerprint = table.concat(parts, "|")
  return plan
end

-- The most steps a plan can have in a season: one trade into each tier above
-- the lowest, and each pack type opened at most once (Chain opens a tier's
-- held packs once per tier, and every pack opens into one tier). A trade down
-- plan fits too: one trade out of each tier above the lowest at most, and the
-- same openings. The review page builds this many step cards at load.
function Plan.MaxSteps(season)
  return math.max(0, #season.tiers - 1) + #season.products
end

-- Whether a plan only opens packs already in the bags (no trade, no buying):
-- it needs neither Vaskarn nor the buying checks
function Plan.OpenOnly(plan)
  if type(plan) ~= "table" or type(plan.steps) ~= "table" or #plan.steps == 0 then return false end
  for _, step in ipairs(plan.steps) do
    if step.kind ~= "open" then return false end
  end
  return true
end

-- Whether a plan's first step opens packs you have (Task #296): such a plan
-- can be reviewed and started anywhere, since opening needs no vendor; its
-- first purchase waits for Vaskarn as a "Talk to Vaskarn" step and is
-- re-quoted live there, refusing on any change from the approved terms
function Plan.StartsWithOpen(plan)
  return type(plan) == "table" and type(plan.steps) == "table" and plan.steps[1] ~= nil and plan.steps[1].kind == "open"
end

-- The Get page's chosen route. routes = { { key, kind ("trade" or "plan"),
-- open, ok, down, max } }: the player's pick (`picked`, a route key) while it
-- works (or while no amount is typed, `hasAmount` false), else the plan when
-- it works (Cobanyte, 2026-10-01: "Plan first", over a single trade up),
-- else the first route that works, else the open route that gives the most.
-- A trade down is never chosen for you, one that runs as a plan (Task #557)
-- included: only your own click picks it.
function Plan.ChooseRoute(routes, picked, hasAmount)
  for _, r in ipairs(routes) do if r.key == picked and r.open and (r.ok or not hasAmount) then return r end end
  for _, r in ipairs(routes) do if r.ok and r.kind == "plan" and not r.down then return r end end
  for _, r in ipairs(routes) do if r.ok and not r.down then return r end end
  local best
  for _, r in ipairs(routes) do
    if r.open and not r.down and (not best or (r.max or 0) > (best.max or 0)) then best = r end
  end
  return best
end

-- The tiers whose balance a plan into targetKey could spend: every tier below
-- it, or with down every tier above it
function Plan.SourceTiers(season, targetKey, down)
  local list = {}
  local index = Seasons.TierIndex(season, targetKey)
  if down then
    for i = (index or #season.tiers) + 1, #season.tiers do list[#list + 1] = season.tiers[i] end
    return list
  end
  for i = 1, (index or 1) - 1 do list[#list + 1] = season.tiers[i] end
  return list
end

-- Whether a plan step trades down, from a higher tier into a lower one: read
-- from the tiers, since a saved step keeps no flag of its own
function Plan.StepIsDown(season, step)
  if type(step) ~= "table" or step.kind == "open" or not step.from then return false end
  local from, to = Seasons.TierIndex(season, step.from), Seasons.TierIndex(season, step.to)
  return from ~= nil and to ~= nil and from > to
end

-- Whether a plan trades down (any of its trades does)
function Plan.IsDown(season, plan)
  if type(plan) ~= "table" or type(plan.steps) ~= "table" then return false end
  for _, step in ipairs(plan.steps) do
    if Plan.StepIsDown(season, step) then return true end
  end
  return false
end
