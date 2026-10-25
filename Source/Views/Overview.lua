-------------------------------------------------------------------------------
-- CobysCrestExchange Views.Overview: "Which crests do you need?"
--
-- The crest ladder as tiles (Views.Ladder), Myth on top: each tier's icon,
-- balance and the crests waiting in its unopened packs, with the trade up
-- into it between each pair (quiet when open, its reason in red when locked).
-- The crests have no cap (Task #297), so a tile shows no meter.
-- Clicking a tile means "get more of this tier" and opens the source
-- choice. Unopened packs get a banner whose Open Packs button opens the
-- first one at once (Task #484), so the player opens those before buying more.
-------------------------------------------------------------------------------

local Views = CobysCrestExchange.Views
local Window = Views.Window
local T = Views.Text
local UI = CobySuite_CobysCrestExchange.UI
local U = CobySuite_CobysCrestExchange.Utilities
local GOLD = U.Colors.STATUS_GOLD
local GRAY_R, GRAY_G, GRAY_B = unpack(U.Colors.LIGHT_GRAY)   -- the tooltips' labels and notes
local Eligibility = CobysCrestExchange.Eligibility
local E = CobysCrestExchange.Events
local Store = CobysCrestExchange.Store

-- Whether this character has finished an exchange this season (its history
-- holds one that received crests)
local function Exchanged()
  for _, h in ipairs(Store.GetHistory()) do
    if (h.received or 0) > 0 then return true end
  end
  return false
end

local function TileTooltip(tip, tierKey)
  local ctx = Window.Context()
  local t = ctx.obs.tiers and ctx.obs.tiers[tierKey]
  if not t then return end
  tip:AddLine(T.Currency(ctx.season, tierKey))
  tip:AddDoubleLine("Balance", T.Count(t.currency.ok and t.currency.quantity or nil), GRAY_R, GRAY_G, GRAY_B, 1, 1, 1)
  if t.packs > 0 then
    tip:AddDoubleLine("In unopened packs", T.Count(t.packedCrests) .. " (" .. T.Packs(t.packs) .. ")", GRAY_R, GRAY_G, GRAY_B, 1, 1, 1)
  end
  tip:AddLine(" ")
  tip:AddLine("Click to get more " .. T.TierLabel(ctx.season, tierKey) .. " crests.", unpack(U.Colors.INFO_BLUE))
end

local function OnTile(tierKey)
  Window.Go("source", { tier = tierKey, productKey = nil })
  CobysCrestExchange.EventBus:Fire(E.SelectionChanged, { tier = tierKey })
end

-- A framed strip under the ladder: an icon and a line or two of text
local function Strip(host, font, rightInset)
  local strip = CreateFrame("Frame", nil, host, "BackdropTemplate")
  strip:SetBackdrop(U.Backdrops.CONTENT)
  strip:SetBackdropColor(0.15, 0.12, 0.02, 0.9)
  strip:SetBackdropBorderColor(GOLD[1], GOLD[2], GOLD[3], 0.8)
  strip:SetHeight(34)
  strip.Icon = strip:CreateTexture(nil, "ARTWORK")
  strip.Icon:SetSize(24, 24)
  strip.Icon:SetPoint("LEFT", 6, 0)
  strip.Text = strip:CreateFontString(nil, "OVERLAY", font)
  strip.Text:SetPoint("LEFT", strip.Icon, "RIGHT", 8, 0)
  strip.Text:SetPoint("RIGHT", -rightInset, 0)
  strip.Text:SetJustifyH("LEFT")
  strip.Text:SetMaxLines(2)
  return strip
end

local function BuildBanner(host, page)
  local banner = Strip(host, U.Fonts.BODY, 112)
  -- One press starts opening these packs and opens the first (Task #484)
  banner.Button = Views.SecureOpen.CreateStarter(banner, { text = "Open Packs", size = { 100, 22 },
    point = { "RIGHT", banner, "RIGHT", -6, 0 }, productKey = function() return banner.productKey end })
  page.banner = banner
  -- Until the first exchange: the whole flow in one line (Task #236)
  local first = Strip(host, U.Fonts.SMALL, 8)
  first.Icon:SetTexture(CobysCrestExchange.ICON)
  first.Text:SetText("Your first exchange: click a tier, change the amount if you like, check the cost on Review, then Confirm.")
  page.first = first
end

local function Build(host)
  local page = {}
  page.Title = host:CreateFontString(nil, "OVERLAY", U.Fonts.HEADING)
  page.Title:SetPoint("TOPLEFT", 4, -4)
  page.Hint = host:CreateFontString(nil, "OVERLAY", U.Fonts.DATA)
  page.Hint:SetPoint("TOPRIGHT", -4, -8)
  page.Hint:SetTextColor(unpack(U.Colors.LABEL_GRAY))
  page.Hint:SetText("Click a tier to get more")
  page.ladder = Views.Ladder.Create(host, { top = -28, nodeH = 40, gap = 16, onClick = OnTile })
  for _, node in ipairs(page.ladder.nodes) do
    UI.AddDynamicTooltip(node, function(tip, self) TileTooltip(tip, self.tierKey) end, { fillable = true })
  end
  BuildBanner(host, page)
  page.banner:SetPoint("TOPLEFT", page.ladder.frame, "BOTTOMLEFT", 0, -6)
  page.banner:SetPoint("TOPRIGHT", page.ladder.frame, "BOTTOMRIGHT", 0, -6)
  page.first:SetAllPoints(page.banner)
  page.Footer = host:CreateFontString(nil, "OVERLAY", U.Fonts.SMALL)
  page.Footer:SetPoint("BOTTOMLEFT", 4, 30)
  page.Footer:SetPoint("BOTTOMRIGHT", -4, 30)
  page.Footer:SetJustifyH("LEFT")
  page.BeforeButton = UI.CreateButton(host, { text = "Before You Spend...", size = { 150, 22 },
    point = { "BOTTOMLEFT", host, "BOTTOMLEFT", 0, 4 }, onClick = function() Window.Go("before") end })
  page.LocksButton = UI.CreateButton(host, { text = "Trade Requirements", size = { 170, 22 },
    point = { "BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 4 },
    onClick = function() Window.Go("requirements", nil, { "reqKey", "from" }) end })
  return page
end

-- The line under a tier's name: the crests its unopened packs hold, if any
-- ("+20 in 2 packs"); the count beside it is what you hold now
local function TileSub(t)
  if (t.packs or 0) <= 0 then return "" end
  return string.format("+%s in %s", T.Count(t.packedCrests), T.Packs(t.packs))
end

-- The trade up into each tier: only a locked one says anything (why, in
-- red; its hover says what exactly is missing, a click opens its
-- requirements). An open trade is priced on the Get page, so its line stays
-- quiet (Cobanyte, 2026-10-05: "Trade up 30 for 10" wasn't helpful)
local function LinkFor(ctx, product)
  local season = ctx.season
  local result = Eligibility.ForTrade(season, product, ctx.obs)
  if result.state == "locked" then
    return { state = "locked",
      label = U.WrapColor(U.Colors.LABEL_GRAY, "Locked:  ")
        .. U.WrapColor(U.Colors.WARNING_RED, Views.Requirements.ShortReason(result)),
      tooltip = function(tip) Views.Requirements.AddTooltip(tip, season, product, result) end,
      onClick = function() Window.Go("requirements", { reqKey = product.key, from = "overview" }) end }
  end
  return { state = "idle" }
end

local function Model(ctx)
  local model = { season = ctx.season, nodes = {}, links = {} }
  for _, tier in ipairs(ctx.season.tiers) do
    local t = ctx.obs.tiers[tier.key]
    if t then
      model.nodes[tier.key] = { value = T.Count(t.currency.ok and t.currency.quantity or nil), sub = TileSub(t),
        icon = t.currency.icon }
    end
  end
  for _, product in ipairs(ctx.season.products) do
    if product.kind == "up" then model.links[product.to] = LinkFor(ctx, product) end
  end
  return model
end

local function RefreshBanner(page, ctx)
  local banner = page.banner
  banner.productKey = nil
  if not ctx.view.order and not ctx.view.plan then
    -- The first kind of pack held
    local product
    for _, p in ipairs(ctx.season.products) do
      if not product and (ctx.obs.packs[p.key] or 0) > 0 and ctx.obs.tiers[p.to] then product = p end
    end
    if product then
      local n = ctx.obs.packs[product.key]
      banner.productKey = product.key
      banner.Icon:SetTexture(product.itemID and CobysCrestExchange.Seams.Call("ItemIcon", product.itemID) or 134400)
      banner.Text:SetText(string.format("%s of %s ready to open (%s crests)",
        T.Packs(n), T.Tier(ctx.season, product.to), T.Count(n * product.yield)))
    end
  end
  banner:SetShown(banner.productKey ~= nil)
end

-- The first-exchange line gives way to the banner, to anything under way and
-- to a footer of more than one line (a notice, or a refused buy), so it never
-- crowds what the player has to act on
local function RefreshFirst(page, ctx)
  local footerFits = (page.Footer:GetStringHeight() or 0) <= 16 and not ctx.view.advisorOnly
  page.first:SetShown(not page.banner:IsShown() and not ctx.view.order and not ctx.view.plan and footerFits
    and not Exchanged())
end

local function RefreshFooter(page, ctx)
  local lines = {}
  local notice = T.Notice(ctx.view.notice)
  if notice then lines[#lines + 1] = notice end
  if not (ctx.obs.merchant and ctx.obs.merchant.isExchange) then
    local seen = ctx.obs.lastSeen
    lines[#lines + 1] = seen and seen.seenAt and seen.seenAt > 0
      and ("Trades last seen at Vaskarn on " .. T.Date(seen.seenAt) .. ". Visit him in Silvermoon to exchange.")
      or "Visit Vaskarn in Silvermoon to exchange."
  end
  if ctx.view.advisorOnly then
    lines[#lines + 1] = "Buying from this window was refused by the game. Buy from Vaskarn's own list; this window keeps counting."
  end
  page.Footer:SetText(table.concat(lines, "\n"))
end

local page = Window.AddPage("overview", Build)
function page:Refresh(ctx)
  if not ctx.season then
    self.Title:SetText("This season's crests aren't known to this version yet.")
    self.ladder:Render(nil)
    self.banner:Hide()
    self.first:Hide()
    self.Footer:SetText("Type /ce dump for a report you can send in.")
    return
  end
  self.Title:SetText("Which crests do you need?")
  self.ladder:Render(Model(ctx))
  RefreshBanner(self, ctx)
  RefreshFooter(self, ctx)
  RefreshFirst(self, ctx)
end
