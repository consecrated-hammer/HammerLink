local addonName, ns = ...

_G.HammerLink = ns
ns.name = addonName
ns.VERSION = "1.4.0"
ns.PREFIX = "HL1:"

local MAX_CACHED_PROFESSION_RECIPES = 8192
local DEFAULT_EXPORT_FORMAT = "ai"
-- How solid the export windows' backing is. Text and controls stay opaque.
local DEFAULT_WINDOW_OPACITY, MIN_WINDOW_OPACITY, MAX_WINDOW_OPACITY = 1, 0.5, 1

local DEFAULT_OPTIONS = {
    equipment = true,
    bagItems = true,
    bank = true,
    warbandBank = true,
    guildBank = true,
    voidStorage = true,
    currentSpellbook = true,
    talents = true,
    vault = true,
    currencyCaps = true,
    currencies = true,
    reputations = true,
    decorInventory = true,
    questLog = true,
    professionRecipes = true,
    achievements = false,
    questHistory = false,
}

function ns.IsForeverClient()
    local target = ns.GetMetadata and ns.GetMetadata("X-HammerLink-Target")
    if type(target) == "string" and target:find("Camelot", 1, true) then return true end
    if not GetBuildInfo then return false end
    local ok, _, _, _, tocVersion = pcall(GetBuildInfo)
    return ok and tocVersion == 16001
end

function ns.IsExportSupported(category)
    if category == "voidStorage" then return type(GetVoidItemInfo) == "function" end
    if category == "warbandBank" then
        return C_Bank ~= nil and type(C_Bank.FetchPurchasedBankTabData) == "function" and Enum ~= nil and Enum.BankType ~= nil and Enum.BankType.Account ~= nil
    end
    -- Forever has neither Housing, the Great Vault, nor confirmed support for the Retail wallet APIs.
    -- Omit those systems
    -- entirely rather than showing misleading unavailable export choices.
    return not (ns.IsForeverClient() and (category == "vault" or category == "decorInventory"
        or category == "currencyCaps" or category == "currencies"))
end

function ns.GetExportOptions()
    return ns.db and ns.db.options or DEFAULT_OPTIONS
end

function ns.IsExportEnabled(category)
    if category == "achievements" or category == "questHistory" then return ns.GetExportOptions()[category] == true end
    return ns.IsExportSupported(category) and ns.GetExportOptions()[category] ~= false
end

function ns.ResetExportOptions()
    ns.db.options = {}
    for category, enabled in pairs(DEFAULT_OPTIONS) do ns.db.options[category] = enabled end
end

function ns.GetExportFormat()
    local format = ns.db and ns.db.exportFormat
    if format == "compact" or format == "ai" then return format end
    return DEFAULT_EXPORT_FORMAT
end

function ns.SetExportFormat(format)
    if not ns.db or (format ~= "compact" and format ~= "ai") then return false end
    ns.db.exportFormat = format
    if ns.ExportFormatChanged then ns.ExportFormatChanged() end
    return true
end

-- Snaps to 5% steps inside the allowed range; nil for anything unreadable.
local function windowOpacity(value)
    value = tonumber(value)
    if not value or value ~= value then return nil end
    value = math.floor(value * 20 + 0.5) / 20
    return math.max(MIN_WINDOW_OPACITY, math.min(MAX_WINDOW_OPACITY, value))
end

function ns.GetWindowOpacity()
    return windowOpacity(ns.db and ns.db.windowOpacity) or DEFAULT_WINDOW_OPACITY
end

function ns.SetWindowOpacity(value)
    value = windowOpacity(value)
    if not ns.db or not value then return false end
    ns.db.windowOpacity = value
    if ns.ApplyWindowOpacity then ns.ApplyWindowOpacity() end
    return true
end

local DECOR_RETRY_SECONDS, DECOR_ATTEMPTS, DECOR_WAIT_SECONDS = 10, 12, 60
local decorSearcher, decorRun, decorPending, searchHadCounts = nil, 0, false, false

-- Entries can load before the owned counts. Until the counts arrive, the
-- storage limit is 0 and the list is only what's left to redeem, plus a few
-- stored copies. Blizzard's storage panel hides its total then too.
local function decorCountsLoaded()
    return not C_HousingCatalog.GetDecorMaxOwnedCount or C_HousingCatalog.GetDecorMaxOwnedCount() ~= 0
end

-- The unfiltered catalogue always has entries, so an empty result means the
-- client hasn't loaded it yet.
local function captureDecor()
    if not (searchHadCounts and decorCountsLoaded()) then return false end
    local entries = decorSearcher.GetCatalogSearchResults and decorSearcher:GetCatalogSearchResults() or {}
    if #entries == 0 then return false end
    decorPending = false
    local packedItems = {}
    for _, entryID in ipairs(entries or {}) do
        local info = C_HousingCatalog.GetCatalogEntryInfo and C_HousingCatalog.GetCatalogEntryInfo(entryID)
        local owned = info and ((info.totalNumStored or 0) > 0 or (info.totalNumPlaced or 0) > 0 or (info.remainingRedeemable or 0) > 0)
        if owned and type(info.recordID) == "number" and type(info.name) == "string" and info.name ~= "" then
            local flags = (info.isUniqueTrophy and 1 or 0)
                + (info.isAllowedIndoors and 2 or 0)
                + (info.isAllowedOutdoors and 4 or 0)
            -- Fixed-position rows avoid repeating nine JSON field names
            -- for every decor entry. The importer expands these back to
            -- the public object shape after validating the whole list.
            packedItems[#packedItems + 1] = {
                info.recordID, info.name,
                type(info.itemID) == "number" and info.itemID or 0,
                type(info.iconTexture) == "number" and info.iconTexture or 0,
                info.totalNumStored or 0, info.totalNumPlaced or 0,
                info.remainingRedeemable or 0, info.destroyableInstanceCount or 0,
                flags,
            }
        end
    end
    table.sort(packedItems, function(a, b) return (a[2] or "") < (b[2] or "") end)
    local totalOwned, exemptOwned
    if C_HousingCatalog.GetDecorTotalOwnedCount then
        local totalsOK, owned, exempt = pcall(C_HousingCatalog.GetDecorTotalOwnedCount)
        if totalsOK then totalOwned, exemptOwned = owned, exempt end
    end
    local firstLoad = not (ns.decorInventory and ns.decorInventory.available)
    ns.decorInventory = {
        available = true, capturedAt = time(), packedItems = packedItems,
        totalOwnedCount = totalOwned,
        exemptOwnedCount = exemptOwned,
        maxOwnedCount = C_HousingCatalog.GetDecorMaxOwnedCount and C_HousingCatalog.GetDecorMaxOwnedCount() or nil,
        scope = "account_housing_catalog",
        truncated = false,
    }
    if ns.DecorInventoryChanged then ns.DecorInventoryChanged(firstLoad) end
    return true
end

-- A search started at login can finish without calling back, so check on it.
local function runDecorSearch(run, attempt)
    if run ~= decorRun or not decorPending then return end
    local searching = decorSearcher.IsSearchInProgress and decorSearcher:IsSearchInProgress()
    if attempt > 1 and not searching and captureDecor() then return end
    local loaded = decorCountsLoaded()
    if not searching and decorSearcher.RunSearch and (loaded or attempt <= DECOR_ATTEMPTS) then
        if loaded and not searchHadCounts then attempt = 1 end -- The counts just loaded, so allow a full set of retries.
        searchHadCounts = loaded
        decorSearcher:RunSearch()
    end
    if decorPending and not loaded and attempt >= DECOR_ATTEMPTS then
        -- The counts can take much longer, so keep a light check going.
        C_Timer.After(DECOR_WAIT_SECONDS, function() runDecorSearch(run, attempt + 1) end)
    elseif decorPending and attempt < DECOR_ATTEMPTS then
        C_Timer.After(DECOR_RETRY_SECONDS, function() runDecorSearch(run, attempt + 1) end)
    else
        decorPending = false -- The next export starts a fresh search.
    end
end

function ns.RefreshDecorInventory()
    if not C_HousingCatalog or not C_HousingCatalog.CreateCatalogSearcher then
        ns.decorInventory = { available = false, reason = "The Retail Housing Catalog API is unavailable in this client." }
        return
    end
    if not decorSearcher then
        local searcher = C_HousingCatalog.CreateCatalogSearcher()
        if not searcher then
            ns.decorInventory = { available = false, reason = "The Retail Housing Catalog could not be opened for this character." }
            return
        end
        decorSearcher = searcher
        if searcher.SetAutoUpdateOnParamChanges then searcher:SetAutoUpdateOnParamChanges(false) end
        -- Stored-only hides an entry once all copies are placed. Search the catalog
        -- and retain only entries the player actually owns, so fully placed
        -- decor remains part of the inventory.
        if searcher.SetStoredOnly then searcher:SetStoredOnly(false) end
        if searcher.SetBaseVariantOnly then searcher:SetBaseVariantOnly(true) end
        -- The same starting filters as Blizzard's catalogue.
        if searcher.SetCollected then searcher:SetCollected(true) end
        if searcher.SetUncollected then searcher:SetUncollected(true) end
        if searcher.SetAllowedIndoors then searcher:SetAllowedIndoors(true) end
        if searcher.SetAllowedOutdoors then searcher:SetAllowedOutdoors(true) end
        if searcher.SetEditorModeContext and Enum and Enum.HouseEditorMode then
            searcher:SetEditorModeContext(Enum.HouseEditorMode.BasicDecor)
        end
        if searcher.SetResultsUpdatedCallback then searcher:SetResultsUpdatedCallback(captureDecor) end
    end
    decorPending, decorRun = true, decorRun + 1
    runDecorSearch(decorRun, 1)
end

function ns.GetDecorInventory()
    if ns.decorInventory then return ns.decorInventory end
    if not decorPending then ns.RefreshDecorInventory() end
    return ns.decorInventory or { available = false, reason = "Housing decor inventory is loading; wait a moment then export again." }
end

local function recipeLineName(info, fallback)
    if type(fallback) == "string" and fallback ~= "" then return fallback end
    if type(info) ~= "table" then return "Unknown profession" end
    local professionName = type(info.professionName) == "string" and info.professionName or "Unknown profession"
    local expansionName = type(info.expansionName) == "string" and info.expansionName or ""
    if expansionName ~= "" and not professionName:find(expansionName, 1, true) then
        return expansionName .. " " .. professionName
    end
    return professionName
end

local function currentProfessionInfo()
    if not C_TradeSkillUI then return nil end
    for _, getter in ipairs({ C_TradeSkillUI.GetChildProfessionInfo, C_TradeSkillUI.GetBaseProfessionInfo }) do
        if getter then
            local ok, info = pcall(getter)
            if ok and type(info) == "table" and type(info.professionID) == "number" and info.professionID > 0 then return info end
        end
    end
    return nil
end

local function cachedRecipeCount(cache)
    local count = 0
    for _, line in pairs(cache.lines or {}) do
        for _ in pairs(type(line) == "table" and line.recipes or {}) do count = count + 1 end
    end
    return count
end

local function currentCharacterKey()
    if not UnitFullName then return nil end
    local name, realm = UnitFullName("player")
    realm = realm or (GetRealmName and GetRealmName())
    if type(name) ~= "string" or name == "" or type(realm) ~= "string" or realm == "" then return nil end
    return name .. "@" .. realm
end

local function professionRecipeCache(create)
    local characterKey = currentCharacterKey()
    if not characterKey then return nil end
    local caches = ns.db.professionRecipesByCharacter
    if not caches and not create then return nil end
    if not caches then
        -- The short-lived development build wrote one account-wide recipe
        -- cache. It has no character provenance, so carrying it forward would
        -- risk assigning recipes to the wrong character. Re-open professions
        -- once to repopulate the safe per-character cache instead.
        ns.db.professionRecipes = nil
        caches = {}
        ns.db.professionRecipesByCharacter = caches
    end
    local cache = caches[characterKey]
    if not cache and create then
        cache = { lines = {}, truncated = false, recipeCount = 0 }
        caches[characterKey] = cache
    end
    return cache
end

-- Someone else's profession window reports their levels, not this character's.
local function viewingAnotherCrafter()
    for _, name in ipairs({ "IsTradeSkillLinked", "IsTradeSkillGuild", "IsTradeSkillGuildMember", "IsNPCCrafting" }) do
        local check = C_TradeSkillUI and C_TradeSkillUI[name]
        if check then
            local ok, value = pcall(check)
            if ok and value then return true end
        end
    end
    return false
end

local function readable(value, kind)
    return not (issecretvalue and issecretvalue(value)) and type(value) == kind
end

-- The client answers 0/0 for a line it hasn't loaded, so zeros are never saved.
local function saveSkillLevel(line, level, maximum)
    if not readable(level, "number") or not readable(maximum, "number") or level <= 0 or maximum <= 0 then return false end
    line.skillLevel, line.maxSkillLevel, line.skillCapturedAt = level, maximum, time()
    return true
end

local function skillLineInfo(skillLineID)
    local getter = C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID
    if not getter then return nil end
    local ok, info = pcall(getter, skillLineID)
    return ok and type(info) == "table" and info or nil
end

-- Every expansion line the client knows of, as { [parent ID] = { line, ... } }.
-- Nil until the client has loaded its list.
local function clientSkillLines()
    local getter = C_TradeSkillUI and C_TradeSkillUI.GetAllProfessionTradeSkillLines
    if not getter then return nil end
    local ok, ids = pcall(getter)
    if not ok or type(ids) ~= "table" or #ids == 0 then return nil end
    local byParent = {}
    for _, skillLineID in ipairs(ids) do
        local info = skillLineInfo(skillLineID)
        local parent = info and info.parentProfessionID
        if parent and parent ~= skillLineID then
            byParent[parent] = byParent[parent] or {}
            table.insert(byParent[parent], {
                skillLineID = skillLineID, professionID = parent, name = recipeLineName(info),
                professionName = info.professionName, expansionName = info.expansionName, recipes = {},
            })
        end
    end
    return byParent
end

-- Retail has a line per expansion, and only the title says which one a rank
-- belongs to. Forever has one line per profession, so a lone line is enough.
local function matchSkillLine(lines, professionID, title)
    local only, named, count, namedCount = nil, nil, 0, 0
    for _, line in pairs(lines) do
        if type(line) == "table" and line.professionID == professionID and line.skillLineID ~= professionID then
            only, count = line, count + 1
            if title and (line.name == title or line.professionName == title) then
                named, namedCount = line, namedCount + 1
            end
        end
    end
    if namedCount == 1 then return named, count end
    return ns.IsForeverClient() and count == 1 and only or nil, count
end

-- Reads current skill levels without a profession window. Recipes and their
-- capture time are left alone. An empty answer (early in login, or while
-- logging out) changes nothing.
function ns.RefreshProfessionSkills()
    if not ns.db or not GetProfessions or not GetProfessionInfo then return false end
    local cache = professionRecipeCache(false)
    local changed = false
    if cache and type(cache.lines) == "table" and not viewingAnotherCrafter() then
        for _, line in pairs(cache.lines) do
            local info = type(line) == "table" and skillLineInfo(line.skillLineID)
            if info and saveSkillLevel(line, info.skillLevel, info.maxSkillLevel) then changed = true end
        end
    end

    local ok, slots = pcall(function() return { GetProfessions() } end)
    local clientLines, askedClient
    for _, slot in pairs(ok and slots or {}) do
        local infoOK, name, _, rank, maxRank, _, _, professionID, _, _, _, title = pcall(GetProfessionInfo, slot)
        if infoOK and readable(professionID, "number") and professionID > 0 and readable(name, "string")
            and saveSkillLevel({}, rank, maxRank) then
            if not readable(title, "string") or title == "" then title = nil end
            local lines = cache and cache.lines or {}
            local line = matchSkillLine(lines, professionID, title)
            if not line then
                if not askedClient then clientLines, askedClient = clientSkillLines(), true end
                local known, knownCount = matchSkillLine(clientLines and clientLines[professionID] or {}, professionID, title)
                line = known and lines[tostring(known.skillLineID)] or known
                -- Archaeology has no expansion lines, so its own ID is the line.
                if not line and knownCount == 0 and (clientLines or ns.IsForeverClient()) then
                    local _, savedCount = matchSkillLine(lines, professionID, title)
                    if savedCount == 0 then
                        line = lines[tostring(professionID)]
                            or { skillLineID = professionID, professionID = professionID, name = name, professionName = name, recipes = {} }
                    end
                end
            end
            if line then
                cache = cache or professionRecipeCache(true)
                if cache then
                    cache.lines = cache.lines or {}
                    saveSkillLevel(line, rank, maxRank)
                    cache.lines[tostring(line.skillLineID)] = line
                    -- Drop the stand-in saved before the real line was known.
                    local standIn = cache.lines[tostring(professionID)]
                    if standIn and standIn ~= line and not next(standIn.recipes or {}) then
                        cache.lines[tostring(professionID)] = nil
                    end
                    changed = true
                end
            end
        end
    end
    return changed
end

-- Retail only exposes a recipe collection while a profession window is loaded.
-- Cache the learned positives per character, never using an unseen recipe as a
-- negative result.  GetAllRecipeIDs is used when the client exposes it; the
-- visible-profession fallback is marked filtered so consumers retain that fact.
function ns.CaptureProfessionRecipes()
    if not ns.db or not C_TradeSkillUI or not C_TradeSkillUI.GetRecipeInfo then return false end
    local getRecipeIDs = C_TradeSkillUI.GetAllRecipeIDs or C_TradeSkillUI.GetFilteredRecipeIDs
    if not getRecipeIDs then return false end
    local idsOK, recipeIDs = pcall(getRecipeIDs)
    if not idsOK or type(recipeIDs) ~= "table" then return false end

    local cache = professionRecipeCache(true)
    if not cache then return false end
    cache.lines = cache.lines or {}
    local recipeCount = type(cache.recipeCount) == "number" and cache.recipeCount or cachedRecipeCount(cache)
    cache.recipeCount = recipeCount
    local baseInfo = currentProfessionInfo()
    local source = C_TradeSkillUI.GetAllRecipeIDs and "all" or "filtered"
    local ownWindow = not viewingAnotherCrafter()
    local changed = false

    for _, recipeID in ipairs(recipeIDs) do
        if type(recipeID) == "number" and recipeID > 0 then
            local infoOK, recipeInfo = pcall(C_TradeSkillUI.GetRecipeInfo, recipeID)
            local learned = infoOK and type(recipeInfo) == "table" and recipeInfo.learned == true
            if not learned and C_TradeSkillUI.IsRecipeProfessionLearned then
                local learnedOK, value = pcall(C_TradeSkillUI.IsRecipeProfessionLearned, recipeID)
                learned = learnedOK and value == true
            end
            if learned and type(recipeInfo) == "table" and type(recipeInfo.name) == "string" and recipeInfo.name ~= "" then
                local professionInfo = nil
                if C_TradeSkillUI.GetProfessionInfoByRecipeID then
                    local professionOK, value = pcall(C_TradeSkillUI.GetProfessionInfoByRecipeID, recipeID)
                    if professionOK and type(value) == "table" then professionInfo = value end
                end
                professionInfo = professionInfo or baseInfo
                local skillLineID, skillLineName
                if C_TradeSkillUI.GetTradeSkillLineForRecipe then
                    local lineOK, lineID, lineName = pcall(C_TradeSkillUI.GetTradeSkillLineForRecipe, recipeID)
                    if lineOK then skillLineID, skillLineName = lineID, lineName end
                end
                skillLineID = skillLineID or (professionInfo and professionInfo.professionID)
                if type(skillLineID) == "number" and skillLineID > 0 then
                    local key = tostring(skillLineID)
                    local line = cache.lines[key]
                    if not line then
                        line = { skillLineID = skillLineID, recipes = {} }
                        cache.lines[key] = line
                    end
                    line.professionID = (professionInfo and (professionInfo.parentProfessionID or professionInfo.professionID)) or line.professionID
                    line.name = recipeLineName(professionInfo, skillLineName)
                    line.professionName = professionInfo and professionInfo.professionName or line.professionName
                    line.expansionName = professionInfo and professionInfo.expansionName or line.expansionName
                    if professionInfo and ownWindow then
                        saveSkillLevel(line, professionInfo.skillLevel, professionInfo.maxSkillLevel)
                    end
                    line.source = source
                    line.capturedAt = time()
                    if not line.recipes[tostring(recipeID)] then
                        if recipeCount < MAX_CACHED_PROFESSION_RECIPES then
                            line.recipes[tostring(recipeID)] = { recipeID = recipeID, name = recipeInfo.name, learned = true }
                            recipeCount = recipeCount + 1
                            cache.recipeCount = recipeCount
                            changed = true
                        else
                            cache.truncated = true
                        end
                    end
                end
            end
        end
    end
    if changed then cache.updatedAt = time() end
    return changed
end

function ns.GetProfessionRecipes()
    ns.RefreshProfessionSkills()
    local cache = ns.db and professionRecipeCache(false)
    if not cache or type(cache.lines) ~= "table" or not next(cache.lines) then
        return {
            available = false, capturedAt = time(), professions = {},
            reason = "One-time setup per character: open each profession once. Reopen that profession after learning something new to refresh HammerLink's saved cache. Unopened professions are unknown, not evidence that the character has no recipes or techniques.",
        }
    end
    local result = { available = true, professions = {}, truncated = cache.truncated == true }
    local total, recipesAt, skillsAt = 0, nil, nil
    for _, cachedLine in pairs(cache.lines) do
        if type(cachedLine) == "table" and type(cachedLine.skillLineID) == "number" and type(cachedLine.recipes) == "table" then
            -- Before 1.3.0, levels were only saved along with the recipes.
            local hasSkill = (cachedLine.maxSkillLevel or 0) > 0
            local line = {
                skillLineID = cachedLine.skillLineID, professionID = cachedLine.professionID,
                name = cachedLine.name or "Unknown profession", professionName = cachedLine.professionName,
                expansionName = cachedLine.expansionName, skillLevel = cachedLine.skillLevel,
                maxSkillLevel = cachedLine.maxSkillLevel, source = cachedLine.source,
                skillCapturedAt = hasSkill and (cachedLine.skillCapturedAt or cachedLine.capturedAt) or nil,
                capturedAt = cachedLine.capturedAt, recipes = {},
            }
            for _, recipe in pairs(cachedLine.recipes) do
                if total >= MAX_CACHED_PROFESSION_RECIPES then result.truncated = true break end
                if type(recipe) == "table" and type(recipe.recipeID) == "number" and type(recipe.name) == "string" then
                    line.recipes[#line.recipes + 1] = { recipeID = recipe.recipeID, name = recipe.name, learned = true }
                    total = total + 1
                end
            end
            table.sort(line.recipes, function(a, b) return a.name == b.name and a.recipeID < b.recipeID or a.name < b.name end)
            if #line.recipes > 0 or hasSkill then
                result.professions[#result.professions + 1] = line
                recipesAt = math.max(recipesAt or 0, line.capturedAt or 0)
                skillsAt = math.max(skillsAt or 0, line.skillCapturedAt or 0)
            end
        end
    end
    table.sort(result.professions, function(a, b) return a.name == b.name and a.skillLineID < b.skillLineID or a.name < b.name end)
    -- The section's time is the recipe list's. Each line dates its own level.
    result.capturedAt = (recipesAt or 0) > 0 and recipesAt or cache.updatedAt or (skillsAt or 0) > 0 and skillsAt or time()
    if total == 0 then
        result.reason = "Skill levels only. Open each profession once to save its recipes and techniques. Until then they're unknown, not missing."
    end
    return result
end

function ns.QueueProfessionRecipeCapture()
    if ns.professionCaptureQueued then return end
    if not C_Timer or not C_Timer.After then
        ns.CaptureProfessionRecipes()
        return
    end
    ns.professionCaptureQueued = true
    C_Timer.After(0, function()
        ns.professionCaptureQueued = false
        ns.CaptureProfessionRecipes()
    end)
end

function ns.GetMetadata(key)
    if C_AddOns and C_AddOns.GetAddOnMetadata then
        local value = C_AddOns.GetAddOnMetadata(addonName, key)
        if value ~= nil then return value end
    end
    return GetAddOnMetadata and GetAddOnMetadata(addonName, key)
end

-- Chat output, settings, commands and the minimap button come from
-- HammerCore (Libs/HammerCore); see Setup.lua.
function ns.Print(message)
    ns.HammerCore.Print(message)
end

local frame = CreateFrame("Frame")
-- Camelot shares Mainline's UI architecture but may not include every Retail
-- game system. Optional-system events must not stop the exporter from loading
-- if (for example) Housing is absent from that game type.
local function registerEventIfAvailable(event)
    return pcall(frame.RegisterEvent, frame, event)
end
for _, event in ipairs({
    "ADDON_LOADED", "PLAYER_LOGIN",
    "HOUSING_STORAGE_UPDATED", "HOUSING_DECOR_PLACE_SUCCESS", "HOUSING_DECOR_REMOVED",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE",
}) do
    registerEventIfAvailable(event)
end
frame:SetScript("OnEvent", function(_, event, loadedName)
    if event == "ADDON_LOADED" then
        if loadedName ~= addonName then return end
        ns.dbWasFresh = type(HammerLinkDB) ~= "table"
        HammerLinkDB = HammerLinkDB or { schemaVersion = 2, options = {} }
        ns.db = HammerLinkDB
        ns.db.schemaVersion = 2
        ns.db.options = ns.db.options or {}
        if ns.db.exportFormat ~= "compact" and ns.db.exportFormat ~= "ai" then
            ns.db.exportFormat = DEFAULT_EXPORT_FORMAT
        end
        for category, enabled in pairs(DEFAULT_OPTIONS) do
            if ns.db.options[category] == nil then ns.db.options[category] = enabled end
        end
        if ns.InitializeAutomaticExportOptions then ns.InitializeAutomaticExportOptions() end
        ns.db.windowOpacity = windowOpacity(ns.db.windowOpacity) or DEFAULT_WINDOW_OPACITY
        ns.HammerCore:Start()
    elseif event == "PLAYER_LOGIN" then
        if ns.IsExportSupported("decorInventory") then ns.RefreshDecorInventory() end
    elseif event == "HOUSING_STORAGE_UPDATED" or event == "HOUSING_DECOR_PLACE_SUCCESS" or event == "HOUSING_DECOR_REMOVED" then
        ns.RefreshDecorInventory()
    elseif event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_LIST_UPDATE" then
        ns.QueueProfessionRecipeCapture()
    end
end)
