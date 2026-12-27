local _, ns = ...

local REFRESH_INTERVAL = 30
local MAX_CHARACTERS = 8
local MAX_REPORT_BYTES = 2 * 1024 * 1024
local queued, exporting, announce, reportedFailure
local nextCapture = 0
local exportStore

function ns.InitializeAutomaticExportOptions()
    if not exportStore then
        exportStore = type(HammerLinkExportsDB) == "table" and HammerLinkExportsDB or ns.db
        if exportStore ~= ns.db then
            local legacyIsCurrent = ns.db.automaticExportStorage == "legacy"
                or ns.db.automaticSnapshots ~= nil or ns.db.automaticReport ~= nil
            for _, key in ipairs({ "automaticSnapshots", "automaticSnapshotOrder", "automaticReport" }) do
                if legacyIsCurrent then exportStore[key] = ns.db[key] end
                ns.db[key] = nil
            end
            ns.db.automaticExportStorage = "companion"
        end
    end
    local manual, saved = ns.GetExportOptions(), ns.db.automaticExportOptions
    if type(saved) == "table" then
        -- Quest history came later. It's opt-in, so it follows the manual choice once.
        if saved.questHistory == nil then saved.questHistory = manual.questHistory == true end
        return
    end
    ns.db.automaticExportOptions = {}
    for _, category in ipairs(ns.GetAutomaticExportCategories()) do
        ns.db.automaticExportOptions[category.key] = manual[category.key] ~= false
    end
    ns.db.automaticExportOptions.questHistory = manual.questHistory == true
end

function ns.GetAutomaticExportFormat()
    local format = ns.db.automaticExportFormat
    if format == "report" or format == "both" then return format end
    return "compact"
end

function ns.IsAutomaticSnapshotEnabled()
    return ns.db and ns.db.automaticSnapshot == true
end

function ns.GetLatestAutomaticReport()
    local guid = UnitGUID("player")
    if (issecretvalue and issecretvalue(guid)) or not guid then return end
    local report = exportStore.automaticReport
    if report and report.guid == guid then return report.text end
end

local function saveCapture(guid, code, report)
    if exportStore == ns.db then ns.db.automaticExportStorage = "legacy" end
    if code then
        exportStore.automaticSnapshots = exportStore.automaticSnapshots or {}
    end
    if exportStore.automaticSnapshots then exportStore.automaticSnapshots[guid] = code end
    -- A readable report is larger than an import code. Only keep the latest.
    exportStore.automaticReport = report and { guid = guid, text = report } or nil
    if code then
        local order = exportStore.automaticSnapshotOrder or {}
        exportStore.automaticSnapshotOrder = order
        for index, previous in ipairs(order) do
            if previous == guid then table.remove(order, index) break end
        end
        order[#order + 1] = guid
        if #order > MAX_CHARACTERS then exportStore.automaticSnapshots[table.remove(order, 1)] = nil end
    end
    if announce then print("HammerLink: Snapshot ready. Reload or log out to save it.") end
    announce, reportedFailure = false, false
end

local function fail(message)
    if not reportedFailure then print("HammerLink: " .. message) end
    reportedFailure, announce = true, false
end

local function queueSnapshot(delay, retries)
    if queued or not ns.IsAutomaticSnapshotEnabled() then return end
    queued = C_Timer.NewTimer(math.max(delay, nextCapture - GetTime()), function()
        queued = nil
        if not ns.IsAutomaticSnapshotEnabled() then return end
        if exporting or InCombatLockdown() then
            queueSnapshot(5)
            return
        end
        local guid = UnitGUID("player")
        local name, realm = UnitFullName("player")
        if (issecretvalue and issecretvalue(guid)) or not guid or not name or not (realm or GetRealmName()) then
            if (retries or 0) < 3 then queueSnapshot(3, (retries or 0) + 1) end
            return
        end
        nextCapture = GetTime() + REFRESH_INTERVAL
        -- Default all sections off. Only explicitly allowed background categories can run.
        local options = ns.GetAutomaticExportOptions()
        local format = ns.GetAutomaticExportFormat()
        exporting = ns.CollectSnapshotAsync(options, format ~= "compact", function(snapshot, report, failure)
            exporting = nil
            if not ns.IsAutomaticSnapshotEnabled() then return end
            if failure == "combat" then
                nextCapture = 0
                queueSnapshot(5)
                return
            elseif failure == "collect" then
                fail("Could not collect an automatic snapshot.")
                return
            elseif failure or (report and #report > MAX_REPORT_BYTES) then
                fail("Could not prepare the automatic report. Choose fewer categories.")
                return
            end
            if not snapshot.character.name or not snapshot.character.realm then return end
            if format == "report" then
                saveCapture(guid, nil, report)
                return
            end
            exporting = ns.BuildExportAsync(snapshot, function(code)
                exporting = nil
                if not ns.IsAutomaticSnapshotEnabled() then return end
                if not code then
                    fail("Could not prepare an automatic snapshot. Choose fewer export categories.")
                    return
                end
                saveCapture(guid, code, report)
            end, nil, true)
        end)
    end)
end

local function discardPendingSnapshots()
    if queued then queued:Cancel() end
    if exporting then exporting() end
    queued, exporting, reportedFailure = nil, nil, false
    nextCapture = 0
    exportStore.automaticSnapshots, exportStore.automaticReport, exportStore.automaticSnapshotOrder = nil, nil, nil
    if exportStore == ns.db then ns.db.automaticExportStorage = "legacy" end
end

local function refreshChoices()
    if not ns.IsAutomaticSnapshotEnabled() then return end
    -- Choices apply to the account. Do not send older, unsynced payloads that
    -- could still include an opt-out category for another character.
    discardPendingSnapshots()
    queueSnapshot(0)
end

function ns.GetAutomaticExportOptions()
    ns.InitializeAutomaticExportOptions()
    return ns.db.automaticExportOptions
end

function ns.SetAutomaticExportCategory(category, enabled)
    ns.GetAutomaticExportOptions()[category] = enabled == true
    refreshChoices()
end

function ns.SetAutomaticExportFormat(format)
    ns.db.automaticExportFormat = format
    refreshChoices()
end

function ns.SetAutomaticSnapshotEnabled(enabled)
    ns.db.automaticSnapshot = enabled == true
    if enabled then
        announce = true
        queueSnapshot(0)
    else
        announce = false
        discardPendingSnapshots()
    end
end

local EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED",
    "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "UPDATE_FACTION",
    "BANKFRAME_CLOSED", "GUILDBANKFRAME_CLOSED", "TRADE_SKILL_CLOSE", "SKILL_LINES_CHANGED" }
if not ns.IsForeverClient() then
    -- Currencies, the Great Vault and talent loadouts only export on Retail.
    for _, event in ipairs({ "CURRENCY_DISPLAY_UPDATE", "WEEKLY_REWARDS_UPDATE", "TRAIT_CONFIG_UPDATED" }) do
        EVENTS[#EVENTS + 1] = event
    end
end
local events = CreateFrame("Frame")
for _, event in ipairs(EVENTS) do pcall(events.RegisterEvent, events, event) end
events:SetScript("OnEvent", function(_, event, currencyID)
    -- Without a currency ID the list was only redrawn, which an export does itself.
    if event == "CURRENCY_DISPLAY_UPDATE" and not currencyID then return end
    if event == "SKILL_LINES_CHANGED" and not (ns.IsAutomaticSnapshotEnabled()
        and ns.GetAutomaticExportOptions().professionRecipes) then return end
    queueSnapshot(2)
end)

-- The housing catalogue answers a few seconds after login, and again whenever
-- decor changes. The login export has already gone without it, so the first
-- answer skips the usual wait. Otherwise a quick relog would save no decor.
function ns.DecorInventoryChanged(firstLoad)
    if not ns.IsAutomaticSnapshotEnabled() or not ns.GetAutomaticExportOptions().decorInventory then return end
    if firstLoad then
        nextCapture = 0
        if queued then queued:Cancel(); queued = nil end
    end
    queueSnapshot(2)
end
