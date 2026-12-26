-- Skill levels without an open profession window. IDs and names match lines
-- saved by both clients.
local now, forever, slots, clientLines, linked = 1000, true, {}, {}, false
local character = "Tester"
function CreateFrame() return { RegisterEvent = function() end, SetScript = function() end } end
function print() end
function time() return now end
function UnitFullName() return character, "Realm" end
local SECRET = {}
function issecretvalue(value) return value == SECRET end
function GetProfessions()
    local indexes = {}
    for index = 1, 6 do indexes[index] = slots[index] and index or nil end
    return unpack(indexes, 1, 6)
end
function GetProfessionInfo(index)
    local slot = slots[index]
    return slot.name, 1, slot.rank, slot.max, 1, 0, slot.id, 0, 0, 0, slot.title
end
C_TradeSkillUI = {
    GetRecipeInfo = function(id) return { name = "Recipe " .. id, learned = true } end,
    GetAllRecipeIDs = function() return { 501 } end,
    GetProfessionInfoByRecipeID = function() return clientLines[2944] end,
    GetTradeSkillLineForRecipe = function() return 2944, "Herbalism" end,
    IsTradeSkillLinked = function() return linked end,
    GetAllProfessionTradeSkillLines = function()
        local ids = {}
        for id in pairs(clientLines) do ids[#ids + 1] = id end
        return ids
    end,
    GetProfessionInfoBySkillLineID = function(id) return clientLines[id] end,
}
local ns = { HammerCore = { Start = function() end, Print = function() end } }
assert(loadfile("Numbers.lua"))("HammerLink", ns)
assert(loadfile("Core.lua"))("HammerLink", ns)
ns.IsForeverClient = function() return forever end

local function info(id, parent, name, level, maximum)
    return { professionID = id, parentProfessionID = parent, professionName = name,
        expansionName = name, skillLevel = level or 0, maxSkillLevel = maximum or 0 }
end
local function saved(id, parent, name, level, maximum, recipeID)
    return { skillLineID = id, professionID = parent, name = name, professionName = name,
        skillLevel = level, maxSkillLevel = maximum, capturedAt = 500,
        recipes = recipeID and { [tostring(recipeID)] = { recipeID = recipeID, name = "Known", learned = true } } or {} }
end
local function reset(lines)
    linked, slots, clientLines = false, {}, {}
    ns.db = {}
    if lines then
        local byID = {}
        for _, line in ipairs(lines) do byID[tostring(line.skillLineID)] = line end
        ns.db.professionRecipesByCharacter = { ["Tester@Realm"] = { lines = byID, recipeCount = #lines, updatedAt = 400 } }
    end
end
local function export()
    local result, byID = ns.GetProfessionRecipes(), {}
    for _, line in ipairs(result.professions) do byID[line.skillLineID] = line end
    return result, byID
end
local function level(line, rank, maximum, message)
    assert(line and line.skillLevel == rank and line.maxSkillLevel == maximum, message)
end

-- Forever: a stale level moves on, and the recipes keep their own age.
reset({ saved(2944, 182, "Herbalism", 89, 150, 1), saved(2943, 356, "Fishing", 20, 75, 2) })
slots = { [1] = { name = "Herbalism", id = 182, rank = 250, max = 300 }, [4] = { name = "Fishing", id = 356, rank = 227, max = 300 } }
now = 2000
local result, lines = export()
level(lines[2944], 250, 300, "herbalism refreshed without its window")
level(lines[2943], 227, 300, "a gap between slots doesn't stop the read")
assert(lines[2944].skillCapturedAt == 2000 and lines[2944].capturedAt == 500, "level and recipes are dated separately")
assert(result.capturedAt == 500, "the section keeps the age of its recipes")
assert(#lines[2944].recipes == 1 and not result.reason, "recipes untouched")

-- Nothing answered: nothing changes, including the time.
slots, now = {}, 3000
result, lines = export()
level(lines[2944], 250, 300, "an empty answer keeps the last level")
assert(lines[2944].skillCapturedAt == 2000, "an empty answer isn't a new reading")
slots = { { name = "Herbalism", id = 182, rank = 0, max = 0 }, { name = "Fishing", id = 356, rank = SECRET, max = SECRET } }
result, lines = export()
level(lines[2944], 250, 300, "zeros aren't a level")
level(lines[2943], 227, 300, "secret values aren't a level")

-- Levels saved before this change were read along with the recipes.
reset({ saved(2944, 182, "Herbalism", 89, 150, 1) })
result, lines = export()
assert(lines[2944].skillCapturedAt == 500, "an old level keeps its old date")

-- Forever, never opened a window.
reset()
slots = { { name = "Skinning", id = 393, rank = 280, max = 300 } }
clientLines = { [2947] = info(2947, 393, "Skinning") }
now = 4000
result, lines = export()
assert(result.available and result.reason, "levels export, and recipes are still called unknown")
level(lines[2947], 280, 300, "the client's own line ID is used")
assert(#lines[2947].recipes == 0 and lines[2947].capturedAt == nil and lines[2947].skillCapturedAt == 4000)

-- If the client hasn't loaded its lines, a stand-in gives way to the real one.
reset()
slots = { { name = "Herbalism", id = 182, rank = 10, max = 75 } }
result, lines = export()
level(lines[182], 10, 75, "stand-in saved")
clientLines = { [2944] = info(2944, 182, "Herbalism", 11, 75) }
slots[1].rank = 11
assert(ns.CaptureProfessionRecipes())
result, lines = export()
assert(#result.professions == 1 and lines[182] == nil, "one line per profession")
level(lines[2944], 11, 75, "real line has the level")
assert(#lines[2944].recipes == 1 and not result.reason)

-- Another player's linked window never supplies this character's level.
linked, slots, now = true, {}, 5000
clientLines[2944] = info(2944, 182, "Herbalism", 300, 300)
ns.CaptureProfessionRecipes()
result, lines = export()
level(lines[2944], 11, 75, "linked window ignored")

-- Retail: the rank belongs to the line named in the title, and nothing else.
forever = false
local function retail()
    reset({ saved(186, 186, "Mining", 300, 800, 1), saved(2572, 186, "Classic Mining", 300, 300, 2),
        saved(2916, 186, "Midnight Mining", 34, 100, 3) })
    clientLines = { [2572] = info(2572, 186, "Classic Mining"), [2881] = info(2881, 186, "Khaz Algar Mining"),
        [2916] = info(2916, 186, "Midnight Mining") }
end
retail()
slots = { { name = "Mining", id = 186, rank = 60, max = 100, title = "Midnight Mining" } }
result, lines = export()
level(lines[2916], 60, 100, "titled line refreshed")
level(lines[2572], 300, 300, "other expansion untouched")
level(lines[186], 300, 800, "base line untouched")
assert(lines[2572].skillCapturedAt == 500, "other expansion not redated")

retail()
slots = { { name = "Mining", id = 186, rank = 20, max = 100, title = "Khaz Algar Mining" } }
result, lines = export()
level(lines[2881], 20, 100, "an unopened expansion gets its own line")
level(lines[2916], 34, 100, "and doesn't touch the saved ones")

for _, title in ipairs({ "", "Mining", "Something Else" }) do
    retail()
    slots = { { name = "Mining", id = 186, rank = 99, max = 100, title = title } }
    result, lines = export()
    assert(#result.professions == 3, "no line invented for an unclear title")
    level(lines[186], 300, 800, "base line not guessed")
    level(lines[2572], 300, 300, "classic not guessed")
    level(lines[2916], 34, 100, "midnight not guessed")
end

-- Lines the client has loaded are refreshed by ID.
retail()
clientLines[2572] = info(2572, 186, "Classic Mining", 299, 300)
result, lines = export()
level(lines[2572], 299, 300, "loaded line refreshed by ID")
level(lines[2916], 34, 100, "unloaded line answers 0/0 and is kept")

-- Archaeology has no expansion lines, but only once the client's list is in.
reset()
slots = { [3] = { name = "Archaeology", id = 794, rank = 500, max = 950, title = "Archaeology" } }
assert(ns.GetProfessionRecipes().available == false and ns.db.professionRecipesByCharacter == nil, "nothing guessed before the list loads")
clientLines = { [2916] = info(2916, 186, "Midnight Mining") }
result, lines = export()
level(lines[794], 500, 950, "archaeology exported")
result, lines = export()
assert(#result.professions == 1)

-- Characters stay separate.
slots, character = {}, "Other"
assert(ns.GetProfessionRecipes().available == false)
io.write("HammerLink profession skill tests passed\n")
