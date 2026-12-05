local _, ns = ...
if not ns.IsForeverClient() then return end

local REFRESH_INTERVAL = 30
local MAX_CHARACTERS = 8
local MAX_REPORT_BYTES = 2 * 1024 * 1024
local queued, exporting, announce, reportedFailure
local nextCapture = 0

function ns.InitializeAutomaticExportOptions()
    if type(ns.db.automaticExportOptions) == "table" then return end
    local manual = ns.GetExportOptions()
    ns.db.automaticExportOptions = {}
    for _, category in ipairs(ns.GetAutomaticExportCategories()) do
        ns.db.automaticExportOptions[category.key] = manual[category.key] ~= false
    end
end

function ns.GetAutomaticExportFormat()
    local format = ns.db.automaticExportFormat
    if format == "report" or format == "both" then return format end
    return "compact"
end

function ns.IsAutomaticSnapshotEnabled()
    return ns.IsForeverClient() and ns.db and ns.db.automaticSnapshot == true
end

function ns.GetLatestAutomaticReport()
    local guid = UnitGUID("player")
    if (issecretvalue and issecretvalue(guid)) or not guid then return end
    local report = ns.db.automaticReport
    if report and report.guid == guid then return report.text end
end

local function saveCapture(guid, code, report)
    if code then
        ns.db.automaticSnapshots = ns.db.automaticSnapshots or {}
    end
    if ns.db.automaticSnapshots then ns.db.automaticSnapshots[guid] = code end
    -- A readable report is larger than an import code. Only keep the latest.
    ns.db.automaticReport = report and { guid = guid, text = report } or nil
    if code then
        local order = ns.db.automaticSnapshotOrder or {}
        ns.db.automaticSnapshotOrder = order
        for index, previous in ipairs(order) do
            if previous == guid then table.remove(order, index) break end
        end
        order[#order + 1] = guid
        if #order > MAX_CHARACTERS then ns.db.automaticSnapshots[table.remove(order, 1)] = nil end
    end
    if announce then print("HammerLink: Snapshot ready. Reload or log out to save it.") end
    announce, reportedFailure = false, false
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
        local ok, snapshot = pcall(ns.BuildSnapshot, options, false)
        if not ok then
            if not reportedFailure then print("HammerLink: Could not collect an automatic snapshot.") end
            reportedFailure = true
            return
        end
        if not snapshot.character.name or not snapshot.character.realm then return end
        local format = ns.GetAutomaticExportFormat()
        local report
        if format ~= "compact" then
            local reportOK, result = pcall(ns.BuildAIReport, snapshot)
            if not reportOK or type(result) ~= "string" or #result > MAX_REPORT_BYTES then
                if not reportedFailure then print("HammerLink: Could not prepare the automatic report. Choose fewer categories.") end
                reportedFailure = true
                announce = false
                return
            end
            report = result
        end
        if format == "report" then
            saveCapture(guid, nil, report)
            return
        end
        exporting = ns.BuildExportAsync(snapshot, function(code)
            exporting = nil
            if not ns.IsAutomaticSnapshotEnabled() then return end
            if not code then
                if not reportedFailure then print("HammerLink: Could not prepare an automatic snapshot. Choose fewer export categories.") end
                reportedFailure = true
                announce = false
                return
            end
            saveCapture(guid, code, report)
        end)
    end)
end

local function discardPendingSnapshots()
    if queued then queued:Cancel() end
    if exporting then exporting() end
    queued, exporting, reportedFailure = nil, nil, false
    nextCapture = 0
    ns.db.automaticSnapshots, ns.db.automaticReport, ns.db.automaticSnapshotOrder = nil, nil, nil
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

local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED",
    "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "UPDATE_FACTION",
    "BANKFRAME_CLOSED", "GUILDBANKFRAME_CLOSED", "TRADE_SKILL_CLOSE" }) do
    pcall(events.RegisterEvent, events, event)
end
events:SetScript("OnEvent", function() queueSnapshot(2) end)
