local elapsed, timers, onEvent, registered = 0, {}
local inCombat, forever = false, true
local guid = "Player-123-ABC"
GetTime = function() return elapsed end
InCombatLockdown = function() return inCombat end
UnitGUID = function() return guid end
UnitFullName = function() return "Example", "Forever" end
CreateFrame = function()
    registered = {}
    return { RegisterEvent = function(_, event) registered[event] = true end, SetScript = function(_, _, handler) onEvent = handler end }
end
C_Timer = { NewTimer = function(delay, callback)
    local timer = { due = elapsed + delay, callback = callback }
    timer.Cancel = function(self) self.cancelled = true end
    timers[#timers + 1] = timer
    return timer
end }

local function advance(seconds)
    elapsed = elapsed + seconds
    for _, timer in ipairs(timers) do
        if not timer.cancelled and timer.due <= elapsed then
            timer.cancelled = true
            timer.callback()
        end
    end
end

local manualOptions = { equipment = true, talents = false }
local lastOptions, pendingCode
local ns = {
    db = {},
    IsForeverClient = function() return forever end,
    GetExportOptions = function() return manualOptions end,
    GetAutomaticExportCategories = function() return { { key = "equipment" }, { key = "talents" } } end,
    CollectSnapshotAsync = function(options, withReport, callback)
        C_Timer.NewTimer(0, function()
            if inCombat then callback(nil, nil, "combat") return end
            lastOptions = options
            callback({ character = { name = "Example", realm = "Forever" } },
                withReport and "# Readable report\nLine two" or nil)
        end)
        return function() end
    end,
    BuildExportAsync = function(_, callback, _, background)
        assert(background, "automated exports use the background budget")
        pendingCode = callback
        return function() pendingCode = nil end
    end,
}

assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(ns.GetAutomaticExportFormat() == "compact")
assert(ns.db.automaticExportOptions.questHistory == false, "quest history is opt-in")
manualOptions.questHistory, ns.db.automaticExportOptions.questHistory = true, nil
ns.InitializeAutomaticExportOptions()
assert(ns.db.automaticExportOptions.questHistory == true, "older settings follow the manual choice")
ns.db.automaticExportOptions.questHistory = false
ns.InitializeAutomaticExportOptions()
assert(ns.db.automaticExportOptions.questHistory == false, "but only once")
onEvent()
advance(2)
assert(not pendingCode and not lastOptions)

manualOptions.equipment = false
ns.SetAutomaticSnapshotEnabled(true)
advance(0)
assert(lastOptions.equipment and lastOptions.talents == false, "automatic settings keep the original selection")
pendingCode("HL1:compact")
assert(ns.db.automaticSnapshots[guid] == "HL1:compact" and not ns.GetLatestAutomaticReport())

ns.SetAutomaticExportCategory("talents", true)
assert(manualOptions.talents == false and not ns.db.automaticSnapshots)
ns.SetAutomaticExportFormat("report")
advance(0)
assert(not ns.db.automaticSnapshots and ns.GetLatestAutomaticReport() == "# Readable report\nLine two")
assert(lastOptions.talents and lastOptions.equipment)

ns.SetAutomaticExportFormat("both")
advance(0)
pendingCode("HL1:both")
assert(ns.db.automaticSnapshots[guid] == "HL1:both" and ns.GetLatestAutomaticReport())

ns.SetAutomaticExportCategory("equipment", false)
advance(0)
ns.SetAutomaticSnapshotEnabled(false)
assert(not pendingCode and not ns.db.automaticSnapshots and not ns.GetLatestAutomaticReport())
ns.InitializeAutomaticExportOptions()
assert(ns.GetAutomaticExportOptions().equipment == false, "reload preserves independent category choices")

print("HammerLink automated export formats, settings migration and cancellation passed")

ns.db.automaticSnapshot = true
ns.db.automaticSnapshots = { [guid] = "HL1:legacy" }
ns.db.automaticSnapshotOrder = { guid }
ns.db.automaticReport = { guid = guid, text = "Legacy report" }
assert(loadfile("data/HammerLink_Exports/Exports.lua"))()
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(ns.IsAutomaticSnapshotEnabled() and ns.GetAutomaticExportOptions().equipment == false)
assert(HammerLinkExportsDB.automaticSnapshots[guid] == "HL1:legacy")
assert(HammerLinkExportsDB.automaticSnapshotOrder[1] == guid)
assert(ns.GetLatestAutomaticReport() == "Legacy report")
assert(not ns.db.automaticSnapshots and not ns.db.automaticReport and not ns.db.automaticSnapshotOrder)

ns.SetAutomaticExportFormat("compact")
advance(0)
pendingCode("HL1:dedicated")
assert(HammerLinkExportsDB.automaticSnapshots[guid] == "HL1:dedicated" and not ns.db.automaticSnapshots)
local companion = HammerLinkExportsDB
HammerLinkExportsDB = nil
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
ns.SetAutomaticSnapshotEnabled(true)
advance(0)
pendingCode("HL1:newer-legacy")
assert(ns.db.automaticExportStorage == "legacy")
HammerLinkExportsDB = companion
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(HammerLinkExportsDB.automaticSnapshots[guid] == "HL1:newer-legacy")

HammerLinkExportsDB = nil
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
ns.SetAutomaticSnapshotEnabled(false)
HammerLinkExportsDB = companion
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(not HammerLinkExportsDB.automaticSnapshots and not ns.GetLatestAutomaticReport())
print("HammerLink dedicated file migration, writes and cleanup passed")

-- Retail: same feature, off until chosen, with its own events.
assert(not registered.CURRENCY_DISPLAY_UPDATE, "Forever keeps its original events")
forever, HammerLinkExportsDB, pendingCode, lastOptions = false, nil, nil, nil
manualOptions = { equipment = true, talents = false }
ns.db = {}
assert(loadfile("data/HammerLink_Exports/Exports.lua"))()
assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(registered.CURRENCY_DISPLAY_UPDATE and registered.WEEKLY_REWARDS_UPDATE and registered.TRAIT_CONFIG_UPDATED)
local timersBefore = #timers
onEvent(nil, "CURRENCY_DISPLAY_UPDATE")
assert(#timers == timersBefore, "redrawing the currency list must not queue another export")
assert(registered.SKILL_LINES_CHANGED, "skill gains refresh the export")
ns.GetAutomaticExportOptions().professionRecipes = nil
onEvent(nil, "SKILL_LINES_CHANGED")
assert(#timers == timersBefore, "skill gains are ignored while professions aren't exported")
ns.GetAutomaticExportOptions().professionRecipes = true
onEvent()
ns.DecorInventoryChanged()
advance(60)
assert(not ns.IsAutomaticSnapshotEnabled() and not lastOptions, "Retail is opt-in")
ns.SetAutomaticSnapshotEnabled(true)
advance(0)
pendingCode("HL1:retail")
assert(HammerLinkExportsDB.automaticSnapshots[guid] == "HL1:retail" and not ns.db.automaticSnapshots)

-- Decor arriving late refreshes the export only when decor is chosen.
advance(60)
pendingCode, lastOptions = nil, nil
ns.DecorInventoryChanged()
advance(60)
assert(not lastOptions, "decor that isn't exported doesn't cause an export")
ns.db.automaticExportOptions.decorInventory = true
ns.DecorInventoryChanged()
advance(2)
assert(lastOptions and pendingCode)
pendingCode("HL1:decor")

-- Later decor changes wait their turn, but the first answer after login doesn't.
pendingCode, lastOptions = nil, nil
ns.DecorInventoryChanged()
advance(2)
assert(not lastOptions, "decor changes keep the usual wait")
ns.DecorInventoryChanged(true)
advance(2)
assert(lastOptions and pendingCode, "the first decor answer exports straight away")
pendingCode("HL1:first-decor")

-- Combat starting during collection throws that attempt away and tries again.
advance(60)
pendingCode, lastOptions = nil, nil
local newTimer = C_Timer.NewTimer
C_Timer.NewTimer = function(delay, callback)
    if delay == 0 then inCombat = true end
    return newTimer(delay, callback)
end
onEvent()
advance(2)
assert(inCombat and not pendingCode)
C_Timer.NewTimer = newTimer
advance(5)
assert(not lastOptions, "nothing is collected in combat")
inCombat = false
advance(5)
assert(lastOptions and pendingCode, "collection resumes after combat")
assert(HammerLinkExportsDB.automaticSnapshots[guid] == "HL1:first-decor", "the last good export is kept meanwhile")

-- A skill gain waits its turn like anything else.
pendingCode("HL1:before-skill")
pendingCode, lastOptions = nil, nil
ns.GetAutomaticExportOptions().professionRecipes = true
onEvent(nil, "SKILL_LINES_CHANGED")
advance(2)
assert(not lastOptions, "a skill gain keeps to the 30 second limit")
advance(30)
assert(lastOptions and pendingCode, "a skill gain refreshes the export")

-- The ninth character pushes out the oldest.
pendingCode("HL1:1")
for index = 2, 9 do
    guid = "Player-" .. index
    advance(60)
    onEvent()
    advance(2)
    pendingCode("HL1:" .. index)
end
local saved = 0
for _ in pairs(HammerLinkExportsDB.automaticSnapshots) do saved = saved + 1 end
assert(saved == 8 and not HammerLinkExportsDB.automaticSnapshots["Player-123-ABC"])
print("HammerLink Retail automated exports passed")
