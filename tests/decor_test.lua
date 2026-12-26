-- The housing catalogue can be slow to load, or finish without calling back.
local timers, runs, changed, created = {}, 0, 0, 0
local results, searching, callback = {}, false, nil
local storedOnly
function CreateFrame() return { RegisterEvent = function() end, SetScript = function() end } end
function GetAddOnMetadata() return "1" end
function time() return 1787200000 end
SlashCmdList = {}
C_Timer = { After = function(_, run) timers[#timers + 1] = run end }
Enum = { HouseEditorMode = { BasicDecor = 1 } }
C_HousingCatalog = {
    CreateCatalogSearcher = function()
        created = created + 1
        return {
            SetStoredOnly = function(_, value) storedOnly = value end,
            SetResultsUpdatedCallback = function(_, run) callback = run end,
            GetCatalogSearchResults = function() return results end,
            IsSearchInProgress = function() return searching end,
            RunSearch = function() runs = runs + 1 end,
        }
    end,
    GetCatalogEntryInfo = function(id)
        return { recordID = id, name = "Decor " .. id, totalNumStored = id == 2 and 0 or 1, totalNumPlaced = 0 }
    end,
}
local ns = { HammerCore = { Start = function() end } }
assert(loadfile("Numbers.lua"))("HammerLink", ns)
assert(loadfile("Core.lua"))("HammerLink", ns)
local first
ns.DecorInventoryChanged = function(firstLoad) changed, first = changed + 1, firstLoad end
local function tick() local run = table.remove(timers, 1); assert(run, "expected a retry"); run() end

ns.RefreshDecorInventory()
assert(runs == 1 and storedOnly == false)
assert(not ns.GetDecorInventory().available and created == 1 and runs == 1, "asking while loading must not restart the search")

callback()
assert(not ns.GetDecorInventory().available, "an empty catalogue hasn't loaded yet")
searching = true
tick()
assert(runs == 1, "a running search is left alone")
searching = false
tick()
assert(runs == 2, "an empty search is run again")

results = { 1, 2, 3 }
tick()
assert(ns.GetDecorInventory().available and #ns.GetDecorInventory().packedItems == 2 and changed == 1,
    "results are read even without a callback")
assert(#timers == 0 and first == true, "retries stop once decor has loaded")

ns.RefreshDecorInventory()
assert(created == 1 and ns.GetDecorInventory().available, "a refresh keeps the last result while it searches")
callback()
tick()
assert(changed == 2 and first == false and #timers == 0)

results, ns.decorInventory = {}, nil
ns.RefreshDecorInventory()
local limit = 0
while #timers > 0 do tick(); limit = limit + 1; assert(limit < 50, "retries must end") end
local before = runs
ns.GetDecorInventory()
assert(runs == before + 1, "a later export tries again")
print("HammerLink decor tests passed")
