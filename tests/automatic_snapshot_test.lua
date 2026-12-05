local elapsed, timers, onEvent = 0, {}
local guid = "Player-123-ABC"
GetTime = function() return elapsed end
InCombatLockdown = function() return false end
UnitGUID = function() return guid end
UnitFullName = function() return "Example", "Forever" end
CreateFrame = function()
    return { RegisterEvent = function() end, SetScript = function(_, _, handler) onEvent = handler end }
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
    IsForeverClient = function() return true end,
    GetExportOptions = function() return manualOptions end,
    GetAutomaticExportCategories = function() return { { key = "equipment" }, { key = "talents" } } end,
    BuildSnapshot = function(options, defaultEnabled)
        assert(defaultEnabled == false)
        lastOptions = options
        return { character = { name = "Example", realm = "Forever" } }
    end,
    BuildAIReport = function() return "# Readable report\nLine two" end,
    BuildExportAsync = function(_, callback)
        pendingCode = callback
        return function() pendingCode = nil end
    end,
}

assert(loadfile("AutoSnapshot.lua"))("HammerLink", ns)
ns.InitializeAutomaticExportOptions()
assert(ns.GetAutomaticExportFormat() == "compact")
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
