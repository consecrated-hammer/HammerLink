local addonName, ns = ...
local HC = ns.HammerCore

-- Declares HammerLink to HammerCore: commands, the minimap clicks (export,
-- and HammerCore's right-click menu), status, diagnostics and About.  The
-- export chooser stays HammerLink's own main tool; settings are HammerCore's
-- window.

local aboutTips = {
    "Every bag slot was inspected. The potions are innocent until opened.",
    "No network requests were made. The bits stayed home.",
    "The Great Vault remembers. HammerLink merely takes notes.",
    "Item links are tiny historical documents with an alarming number of colons.",
    "Your reagent bag has been perceived respectfully.",
    "Compression level nine: because character data deserves a snug blanket.",
    "The readable report speaks fluent robot, but remains perfectly legible to humans.",
}

-- Minimap right-click extras after HammerCore's settings item: open the
-- export chooser, and switch the saved format.  The format rows wait while an
-- export is being built, so it keeps the format it started with.
local FORMATS = { { "ai", "Readable report" }, { "compact", "Import code" } }

function ns.MinimapMenuItems()
    local items = { { text = "Export", func = function() ns.ShowExport() end }, { title = true, text = "Format" } }
    local busy = ns.IsExportGenerating and ns.IsExportGenerating() or false
    local current = ns.GetExportFormat()
    for _, entry in ipairs(FORMATS) do
        local value = entry[1]
        items[#items + 1] = { text = entry[2], checked = current == value, disabled = busy,
            func = function() ns.SetExportFormat(value) end }
    end
    return items
end

-- Highlights for HammerCore's What's new page, newest first. Every
-- CurseForge release gets an entry, fixes included (Kevin, 2026-11-09);
-- HammerCore's tools/whatsnew_check.py fails the release without one. A
-- `page` adds a link to that settings page.
local WHATS_NEW = {
    { version = "1.5.0", date = "2026-12-31", items = {
        { title = "Paperwork, but pretty", text = "HammerLink's settings come in twelve themes, from leafy Ivy to gnomish Cog. Pick one from Theme at the bottom of the window, or go Random for a new look every time. The export windows dress to match.", kind = "new" },
        { title = "Home colours", text = "Your window starts in your race's own theme, such as Moonwell for night elves or Zephyr for Skyborne. Any theme you pick replaces it.", client = "forever", kind = "new" },
        { title = "Fashionably late for Winter Veil", text = "Settings dress up in snow until 2 January, then your own theme comes back by itself. Bah humbug? Turn off Seasonal themes on Visibility.", kind = "new", page = "Visibility" },
        { title = "Wands are gear too", text = "Your equipped wand, bow, gun or relic now shows up in exports.", client = "forever", kind = "fix", page = "Export" },
        { title = "Meet the family", text = "Everything else from the same forge, on one page. Point at a card to flip it over, click it for the CurseForge link.", kind = "new", page = "More addons" },
    } },
    { version = "1.4.0", date = "2026-12-28", items = {
        { title = "Your quest log keeps receipts", text = "Automated exports can now include every quest you've completed. If you already tick Quest history for manual exports, it's on for you.", kind = "new", page = "Export" },
    } },
    { version = "1.3.0", date = "2026-12-27", items = {
        { title = "Retail bags do their own paperwork too", text = "Automated exports now work on Retail, with currencies, the Great Vault and housing decor. Opt in, pick your data, then reload or log out to save the latest export.", client = "retail", kind = "new", page = "Export" },
        { title = "Your professions called, they've levelled up", text = "Exports now read your current skill levels without you opening each profession. Recipes still need the window opened.", kind = "improved", page = "Export" },
        { title = "No currency left behind", text = "Exports now include currencies under collapsed headings, and leave your headings as you had them.", client = "retail", kind = "fix", page = "Export" },
        { title = "Quieter paperwork", text = "Automated exports spread the work over more frames and wait until you're out of combat.", kind = "improved", page = "Export" },
    } },
    { version = "1.2.1", date = "2026-12-23", items = {
        { title = "The link holds", text = "HammerLink is ready for Retail 12.1.7, so WoW stops calling it out of date. Your exports carry on as before.", client = "retail", kind = "improved" },
    } },
    { version = "1.2.0", date = "2026-12-07", items = {
        { title = "Your exports have moved out", text = "With HammerLink Exports enabled on WoW Forever, automated exports go to HammerLink_Exports.lua in SavedVariables. If you sync exports yourself, point your setup at the new file.", kind = "improved", page = "Export" },
    } },
    { version = "1.1.0", date = "2026-12-06", items = {
        { title = "Your bags can do their own paperwork", text = "On WoW Forever, opt in to automated exports and choose your data and format. Reload or log out to save the latest export for your sync setup.", kind = "new", page = "Export" },
    } },
    { version = "1.0.0", date = "2026-11-30", items = {
        { title = "Talents show up for roll call", text = "WoW Forever now exports your active build in both formats. You’ll get the game’s talent code when available, or a list of your talent ranks.", kind = "fix", page = "Export" },
    } },
    { version = "0.15.2", date = "2026-11-15", items = {
        { text = "“Why is this settings input box not inputtable?” Excellent question. You can now type values beside settings sliders.", kind = "improved" },
    } },
    { version = "0.15.1", date = "2026-11-14", items = {
        { title = "A little visual sparkle", text = "HammerLink put on its fancy hat.", kind = "improved" },
    } },
    { version = "0.15.0", date = "2026-11-13", items = {
        { title = "A clearer export workflow", text = "Larger section headings, clear record counts and short setup summaries. Achievements start with All achievements unless you saved another scope. Controls scroll into view when enabled; category names and IDs are searchable.", kind = "improved", page = "Export" },
        { title = "Copy and adjust", text = "Back to choices returns from either copy window to your saved choices. Cached storage shows observation times and partial coverage. Large exports still copy their complete payload.", kind = "improved", page = "Export" },
    } },
    { version = "0.14.0", date = "2026-11-10", items = {
        { title = "Minimap menu", text = "Right-click the minimap button for Export, the export format and settings. Prefer straight to settings? Change Minimap right-click.",
            kind = "new", page = "Visibility" },
        { title = "Settings search", text = "Search box at the top of settings. Type a word, jump to the setting.",
            kind = "new" },
    } },
    { version = "0.13.0", date = "2026-11-09", items = {
        { title = "A fresh coat of paint", text = "Settings got a new look: a cleaner header, switches, a Window scale slider and this What's new page.",
            kind = "improved" },
        { title = "Support links", text = "CurseForge, Discord and Buy me a coffee sit at the bottom of the settings window. Hide them on Visibility.",
            kind = "improved", page = "Visibility" },
        { title = "Export windows", text = "The export chooser, copy window and achievement picker match the new look, solid by default. Window opacity on the Export page if you like a peek through.",
            kind = "improved", page = "Export" },
    } },
    -- History: written after the fact for releases from before What's new.
    { version = "0.12.0", date = "2026-11-01", history = true, items = {
        "Export what your character bank, Warband Bank and guild bank held when you last opened them.",
    } },
    { version = "0.11.0", date = "2026-10-17", history = true, items = {
        "Quest history: every quest you've completed, alongside your current quest log.",
    } },
    { version = "0.10.0", date = "2026-10-02", history = true, items = {
        "Achievements in exports, from Dungeons & Raids up to everything the game will list.",
    } },
    { version = "0.9.0", date = "2026-09-26", history = true, items = {
        { text = "A settings window with your saved export format.", page = "Export" },
        "A lore quiz, and the same commands as every Consecrated Hammer addon.",
    } },
}

HC:Init({
    name = "HammerLink",
    command = "hammerlink",
    aliases = { "hl" },
    savedVariable = "HammerLinkDB",
    db = function() return ns.db end,
    icon = "Interface\\AddOns\\HammerLink\\Textures\\HammerLinkClean",
    legacy = {
        startupMessage = "showStartupMessage",
        minimapAngle = "minimapAngle",
    },
    clientLabel = function() return ns.IsForeverClient() and "WoW Forever" or "Retail" end,
    minimap = {
        icon = "Interface\\AddOns\\HammerLink\\Textures\\HammerLinkClean",
        leftClick = function() ns.ShowExport() end,
        leftClickLabel = "export",
        -- Right-click is HammerCore's menu: settings, then these.
        menu = function() return ns.MinimapMenuItems() end,
    },
    status = function()
        local recipes = ns.GetProfessionRecipes and ns.GetProfessionRecipes() or nil
        return table.concat({
            "Export format: " .. (ns.GetExportFormat() == "ai" and "Readable report" or "Import code"),
            "Profession cache: " .. (recipes and recipes.available and "available" or "not captured"),
        }, "\n")
    end,
    diagnostics = function() return ns.BuildDiagnosticReport() end,
    -- Painted window themes; the player picks in the settings footer.
    skins = { default = "ivy" },
    whatsNew = WHATS_NEW,
    about = {
        note = "FROM THE LINKSMITH",
        tips = aboutTips,
        action = "Forge another link",
    },
})

HC.Commands:Add({ name = "export", section = "Export", help = "Choose and create an export",
    run = function() ns.ShowExport() end })
