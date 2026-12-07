local addonName, ns = ...
local HC = ns.HammerCore
local UI = HC.UI

-- HammerLink's own settings page.  The export chooser remains the place to
-- pick categories; this page holds the saved format and a way back to it.

-- One column: the format names are long.
local function buildManual(panel, y)
    local _
    _, y = UI.Header(panel, "Export preferences", y, "Interface\\Icons\\INV_Misc_Note_01")
    _, y = UI.Dropdown(panel, "Format", "Readable report for you or an AI chat; Import code for the Consecrated Hammer website. Also change this in the chooser or minimap menu. The last choice is remembered.", y,
        { "ai", "compact" }, { "Readable report", "Import code" },
        function() return ns.GetExportFormat() end,
        function(value) ns.SetExportFormat(value) end, nil, 150, 240)
    local manualHelp = ns.SetAutomaticSnapshotEnabled
        and "These settings apply to manual exports. Change background capture in Automated Exports."
        or "Format is shared with the chooser and minimap menu. Category choices are saved in the chooser."
    _, y = UI.Text(panel, manualHelp, y)
    _, y = UI.ActionButton(panel, y, "Open export chooser", function()
        HC.Settings:Hide()
        ns.ShowExport()
    end, "Choose data categories, achievements, quest history, bank storage and professions; generate and copy a Readable report or Import code (HL1 snapshot).", "primary", 180)
    _, y = UI.Header(panel, "Export windows", y)
    -- Percent steps: the slider's fill assumes a range wider than 1.
    _, y = UI.Slider(panel, "Window opacity", "How solid the export windows are.", y, 50, 100, 5,
        function() return math.floor(ns.GetWindowOpacity() * 100 + 0.5) end,
        function(value) ns.SetWindowOpacity(value / 100) end,
        function(value) return math.floor(value + 0.5) .. "%" end)
    _, y = UI.Header(panel, "Category defaults", y)
    local resetButton
    resetButton, y = UI.PageReset(panel, y, function()
        ns.ResetExportOptions()
        if ns.ExportChoicesChanged then ns.ExportChoicesChanged() end
    end, "Reset category defaults", "data category selections")
    resetButton:SetWidth(210)
    UI.AttachHint(resetButton, "Reset category defaults", "Reset only data category selections. Keeps format, window opacity, achievement scope, selected achievement categories and saved observations.")
    return y
end

local function buildAutomatic(panel, y)
    local _
    _, y = UI.Check(panel, "Enable automated exports",
        "With HammerLink Exports enabled, reload or log out to write HammerLink_Exports.lua in your account's SavedVariables folder.", y,
        ns.IsAutomaticSnapshotEnabled, ns.SetAutomaticSnapshotEnabled)
    _, y = UI.Dropdown(panel, "Automatic export format", "WoW Site imports the import code. Readable reports can be copied below.", y,
        { "compact", "report", "both" }, { "Import code", "Readable report", "Both" },
        ns.GetAutomaticExportFormat, ns.SetAutomaticExportFormat, nil, 165, 220)
    _, y = UI.ActionButton(panel, y, "Copy latest report", function()
        local report = ns.GetLatestAutomaticReport()
        if report then
            HC.Copy:Show("Latest automated report", report)
        else
            print("HammerLink: No automated report is ready for this character.")
        end
    end, "Select Readable report or Both to prepare a report.", nil, 165)
    _, y = UI.Header(panel, "Data to export", y)
    _, y = UI.Text(panel, "These choices apply to automated exports on this WoW account.", y)
    for _, category in ipairs(ns.GetAutomaticExportCategories()) do
        local key = category.key
        _, y = UI.Check(panel, category.title, nil, y,
            function() return ns.GetAutomaticExportOptions()[key] == true end,
            function(value) ns.SetAutomaticExportCategory(key, value) end)
    end
    return y
end

local spec = { name = "Export", columns = 1, description = "Export character data from HammerLink." }
if ns.SetAutomaticSnapshotEnabled then
    spec.tabs = {
        { name = "Manual", build = buildManual, columns = 1 },
        { name = "Automated Exports", build = buildAutomatic, columns = 1 },
    }
end
HC.Settings:NewPage(spec, buildManual)
