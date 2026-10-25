-------------------------------------------------------------------------------
-- CobysCrestExchange Currency: a crest balance, read once
--
-- The crests have no cap for the rest of the season (lifted the week of
-- October 20, 2026; Task #297), so only the balance, name and icon matter:
-- any number of packs can be bought and opened.
-------------------------------------------------------------------------------

local Currency = {}
CobysCrestExchange.Currency = Currency

local U = CobySuite_CobysCrestExchange.Utilities
local Seams = CobysCrestExchange.Seams

-- A plain copy of the fields we use, or { ok = false } (a secret or
-- unreadable balance is never guessed)
function Currency.Read(currencyID)
  local info = Seams.Call("CurrencyInfo", currencyID)
  if type(info) ~= "table" then return { ok = false, id = currencyID } end
  local quantity = info.quantity
  if Seams.IsSecret(quantity) or not U.IsFiniteNumber(quantity) then return { ok = false, id = currencyID } end
  local name = info.name
  if Seams.IsSecret(name) or type(name) ~= "string" then name = nil end
  return {
    ok = true,
    id = currencyID,
    name = name,
    icon = not Seams.IsSecret(info.iconFileID) and info.iconFileID or nil,
    quantity = quantity,
  }
end
