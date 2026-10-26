-------------------------------------------------------------------------------
-- CobysCrestExchange Views.Dock: where the exchange window sits
--
-- At the exchange vendor the window docks to the right of Blizzard's
-- merchant window by default (the Where it docks setting: Prefer right,
-- Prefer left, Automatic which tries right then left, or Saved position).
-- A side that doesn't fit
-- on screen falls back to the other side, then to the saved spot. A known
-- neighbor panel docked at the merchant's right edge (Crest Xmute Helper's)
-- is stepped around by docking to that panel's right instead. Neighbors
-- and the merchant window are only read (IsShown, GetLeft, GetRight,
-- sizes and scales) and hooked; nothing of theirs is moved or hidden.
--
-- Away from the vendor, and with Saved position, the window uses its saved
-- spot (dragging it saves it). At the vendor the dock wins (except with Saved
-- position), so a drag there lasts for that visit only. The window never jumps while an exchange
-- is under way, and when the vendor closes it stays exactly where it is on
-- screen (FloatFree).
--
-- While docked, the window's top and bottom edges are both anchored to the
-- merchant window's, so it is exactly as tall as hers at any UI scale. The
-- anchors line up the two borders as drawn, not the two frames: each
-- template draws its border art past its frame by a different amount
-- (BORDER_ART). Docked past a neighbor, the top is anchored to the
-- neighbor and the height set from hers.
--
-- Docked, the window also takes her scale (MatchedScale), so the pair reads
-- as one at any of her sizes: another addon may scale her window. A small
-- watcher of ours compares the two scales while docked and docks again
-- when hers changes; a hook on her OnSizeChanged fits the window again when
-- her size does. The pages are laid out for the window's own size, so in a
-- window shorter than that the content is scaled down to fit
-- (ContentScale). Undocked, the window has its own scale back.
-------------------------------------------------------------------------------

local Views = CobysCrestExchange.Views
local Dock = {}
Views.Dock = Dock

local U = CobySuite_CobysCrestExchange.Utilities

local GAP = 4
local NEIGHBOURS = { "CrestXmutePanel" }

local function State() return COBYS_CREST_EXCHANGE_WINDOW_STATE end

local function AtVendor()
  return MerchantFrame ~= nil and MerchantFrame:IsShown()
    and CobysCrestExchange.Observer.Current().merchant.isExchange == true
end

local function Position()
  local Config = CobysCrestExchange.Config
  return Config.Get(Config.Options.WINDOW_POSITION) or "right"
end

local function InCombat()
  return CobysCrestExchange.Observer.Current().inCombat == true
end

local function Busy()
  local Session = CobysCrestExchange.Session
  local state = Session and Session.State()
  return state and state ~= "IDLE" and state ~= "SELECTING" and state ~= "COMPLETE"
end

-- Docked beside the vendor the window is a fixed panel: its width, the
-- vendor window's height, no resize grip. Floating on its own, it can be
-- resized again (its saved size comes back with RestoreState).
local DOCKED_WIDTH = 400

local function SetResizable(win, resizable)
  if not win.ResizeGrip then return end
  win:SetResizable(resizable)
  win.ResizeGrip:SetShown(resizable)
end

-------------------------------------------------------------------------------
-- The maths (pure)
-------------------------------------------------------------------------------
-- How far each window's border art reaches past its frame, above and
-- below, in the window's own units (the templates' anchors): ours,
-- BasicFrameTemplate's corners 1 above and 5 below; hers, the portrait
-- frame's metal border level with its top and 3 below
local BORDER_ART = {
  ours = { top = 1, bottom = 5 },
  hers = { top = 0, bottom = 3 },
}

-- The anchors' offsets, in our units, that put our border art on hers
-- (ratio: her units in ours)
function Dock.EdgeOffsets(ratio)
  local ours, hers = BORDER_ART.ours, BORDER_ART.hers
  return hers.top * ratio - ours.top, ours.bottom - hers.bottom * ratio
end

-- The scale that gives the window her effective scale under its parent, or
-- nil when either can't be read
function Dock.MatchedScale(herEffective, parentEffective)
  if not (U.IsFiniteNumber(herEffective) and U.IsFiniteNumber(parentEffective)) then return nil end
  if herEffective <= 0 or parentEffective <= 0 then return nil end
  return herEffective / parentEffective
end

-- The window's height docked to hers: her height in our units, less the
-- border offsets; nil when it can't be read
function Dock.FitHeight(herHeight, ratio)
  if not (U.IsFiniteNumber(herHeight) and U.IsFiniteNumber(ratio)) then return nil end
  local top, bottom = Dock.EdgeOffsets(ratio)
  local height = herHeight * ratio + top - bottom
  return height > 0 and height or nil
end

-- The content's scale in a room of `room` for pages laid out for `need`:
-- 1 when it fits (a taller window gives the pages more room), else the
-- scale that fits it exactly; never larger than 1
function Dock.ContentScale(room, need)
  if not (U.IsFiniteNumber(room) and U.IsFiniteNumber(need)) or room <= 0 or need <= 0 then return 1 end
  return math.min(1, room / need)
end

-------------------------------------------------------------------------------
-- Docking
-------------------------------------------------------------------------------
-- Her units in ours (the two can be scaled differently), or 1
local function Ratio(frame)
  local hers, ours = MerchantFrame:GetEffectiveScale(), frame:GetEffectiveScale()
  if U.IsFiniteNumber(hers) and U.IsFiniteNumber(ours) and hers > 0 and ours > 0 then return hers / ours end
  return 1
end

-- Take her scale, keeping the window's own to give back (never in combat:
-- the window holds the secure Open button)
local function MatchScale(frame)
  if InCombat() then return end
  local parent = frame:GetParent() or UIParent
  local scale = Dock.MatchedScale(MerchantFrame:GetEffectiveScale(), parent:GetEffectiveScale())
  if not scale then return end
  if Dock.ownScale == nil then Dock.ownScale = frame:GetScale() end
  if math.abs(frame:GetScale() - scale) > 0.0001 then frame:SetScale(scale) end
end

-- The window's own scale back once it leaves her side
local function RestoreScale(frame)
  if Dock.ownScale == nil or InCombat() then return end
  frame:SetScale(Dock.ownScale)
  Dock.ownScale = nil
end

-- Both edges, on the side DockBeside chose (it anchors the top level)
local EDGES = {
  right = { "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT", GAP },
  left = { "TOPRIGHT", "TOPLEFT", "BOTTOMRIGHT", "BOTTOMLEFT", -GAP },
}

-- Whether a frame is anchored to her window or a neighbor docked at it
local function DockAnchor(relativeTo)
  if relativeTo == nil or relativeTo == UIParent then return false end
  if relativeTo == MerchantFrame then return true end
  for _, name in ipairs(NEIGHBOURS) do
    if relativeTo == _G[name] then return true end
  end
  return false
end

local watcher = CreateFrame("Frame")
watcher:Hide()

-- Dock beside her per the Position setting; false when not docked
local function DockNow(win)
  local position = Position()
  if position == "floating" or not AtVendor() then return false end
  MatchScale(win)
  local side = CobySuite_CobysCrestExchange.UI.DockBeside(win, MerchantFrame, { gap = GAP, prefer = position, neighbours = NEIGHBOURS })
  if not side then return false end
  local ratio = Ratio(win)
  local top, bottom = Dock.EdgeOffsets(ratio)
  local _, anchor = win:GetPoint(1)
  local e = EDGES[side]
  win:ClearAllPoints()
  win:SetPoint(e[1], anchor, e[2], e[5], top)
  if anchor == MerchantFrame then
    win:SetPoint(e[3], MerchantFrame, e[4], e[5], bottom)
  end
  -- the same height set here is what a drag or FloatFree keeps
  local height = Dock.FitHeight(MerchantFrame:GetHeight(), ratio)
  win:SetSize(DOCKED_WIDTH, height or win:GetHeight())
  SetResizable(win, false)
  watcher.frame = win
  watcher:Show()
  return true
end

-- The window's height while docked to her window, else nil (also once a
-- drag has taken it away for the visit)
function Dock.DockedHeight(frame)
  if not AtVendor() then return nil end
  local _, relativeTo = frame:GetPoint(1)
  if not DockAnchor(relativeTo) then return nil end
  return Dock.FitHeight(MerchantFrame:GetHeight(), Ratio(frame))
end

-- The window's pages fitted to where it now is
local function Fit()
  if Views.Window and Views.Window.Fit then Views.Window.Fit() end
end

function Dock.Place(win)
  -- an exchange under way keeps the window where it is; one already beside
  -- her is docked again there, at her scale and height
  if win:IsShown() and Busy() then
    local _, relativeTo = win:GetPoint(1)
    if DockAnchor(relativeTo) then
      DockNow(win)
      Fit()
    end
    return
  end
  if not DockNow(win) then
    RestoreScale(win)
    SetResizable(win, true)
    win:RestoreState()
  end
  Fit()
end

-- Keep a frame exactly where it is on screen, no longer tied to the merchant
-- (its own scale back, its top left corner where it was; a window floating
-- free can be resized again). Also after a drag away from her side, which
-- left her scale on it.
function Dock.FloatFree(frame)
  local _, relativeTo = frame:GetPoint(1)
  if not DockAnchor(relativeTo) and Dock.ownScale == nil then return end
  local left, top, before = frame:GetLeft(), frame:GetTop(), frame:GetEffectiveScale()
  if not left or not top then return end
  RestoreScale(frame)
  local after = frame:GetEffectiveScale()
  local ratio = (before and after and after > 0) and before / after or 1
  frame:ClearAllPoints()
  frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * ratio, top * ratio)
  SetResizable(frame, true)
  Fit()
end

-- A drag at her window ends the dock for the visit: the window's own scale
-- and resize grip back where it was dropped, and that spot saved
function Dock.DragStopped(win)
  local _, relativeTo = win:GetPoint(1)
  if DockAnchor(relativeTo) or Dock.ownScale == nil then return end
  Dock.FloatFree(win)
  win:SaveState()
end

-- While docked: her scale changed (another addon resized her window), so
-- dock again at it; stops once the window is no longer beside her
local CHECK_EVERY = 0.1
watcher:SetScript("OnUpdate", function(self, elapsed)
  self.wait = (self.wait or 0) - elapsed
  if self.wait > 0 then return end
  self.wait = CHECK_EVERY
  local frame = self.frame
  if not (frame and frame:IsShown() and Dock.DockedHeight(frame)) then
    self:Hide()
    return
  end
  if math.abs(MerchantFrame:GetEffectiveScale() - frame:GetEffectiveScale()) > 0.0001 and not InCombat() then
    Dock.Place(frame)
  end
end)

-- Whether the window has a spot of its own saved (the settings' reset button
-- is enabled only then)
function Dock.HasSavedSpot()
  local state = State()
  return state ~= nil and state.exchange ~= nil
end

function Dock.ResetPosition()
  local state = State()
  if state then state.exchange = nil end
  local Window = Views.Window
  if Window and Window.frame:IsShown() then Dock.Place(Window.frame) end
end

-- The Where it docks setting changed: a shown window moves to the new spot
-- now, unless an exchange is under way (Task #538)
function Dock.Reposition()
  local Window = Views.Window
  if Window and Window.frame:IsShown() then Dock.Place(Window.frame) end
end

-- The merchant window can be dragged and closed: when it closes, a window
-- docked to it stays where it is on screen
function Dock.Hook()
  if Dock.hooked or not MerchantFrame then return end
  Dock.hooked = true
  MerchantFrame:HookScript("OnHide", function()
    local frame = Views.Window and Views.Window.frame
    if frame and frame:IsShown() then Dock.FloatFree(frame) end
  end)
  -- her size changed: a docked window takes her height again (two anchors
  -- follow by themselves, a neighbor's dock is set again) and fits its pages
  MerchantFrame:HookScript("OnSizeChanged", function()
    local frame = Views.Window and Views.Window.frame
    if frame and frame:IsShown() and Dock.DockedHeight(frame) then Dock.Place(frame) end
  end)
end
