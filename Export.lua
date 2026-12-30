local addonName, ns = ...

local LibDeflate = assert(ns.LibDeflate, "HammerLink compressor is missing")

-- Keep these aligned with wow-site's HAMMERLINK_LIMITS.
local MAX_DECOMPRESSED_BYTES = 32 * 1024 * 1024
local MAX_ENCODED_LENGTH = 4 * 1024 * 1024
local BACKGROUND_BUDGET = 2 -- milliseconds a frame for automated exports

-- This encoder deliberately handles only values HammerLink emits. Keeping the
-- payload shape explicit avoids serialising arbitrary Blizzard tables whose
-- fields can change or become private between client patches.
local function quote(value, checkpoint)
    if checkpoint and #tostring(value) > 16384 then
        local parts = {}
        value = tostring(value)
        for start = 1, #value, 16384 do
            checkpoint()
            parts[#parts + 1] = quote(value:sub(start, start + 16383)):sub(2, -2)
        end
        return '"' .. table.concat(parts) .. '"'
    end
    return '"' .. tostring(value):gsub('\\', '\\\\'):gsub('"', '\\"')
        :gsub('[%z\1-\31]', function(char) return string.format("\\u%04x", string.byte(char)) end) .. '"'
end

local function encode(value, checkpoint)
    if checkpoint then checkpoint() end
    local kind = type(value)
    if kind == "string" then return quote(value, checkpoint) end
    if kind == "number" then return tostring(value) end
    if kind == "boolean" then return value and "true" or "false" end
    if kind ~= "table" then return "null" end

    local count, maximumIndex, array = 0, 0, true
    for key in pairs(value) do
        if checkpoint then checkpoint() end
        count = count + 1
        if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then
            array = false
        elseif key > maximumIndex then
            maximumIndex = key
        end
    end
    array = array and maximumIndex == count
    if array then
        local values = {}
        for i = 1, count do values[i] = encode(value[i], checkpoint) end
        return "[" .. table.concat(values, ",") .. "]"
    end
    local pairsOut = {}
    for key, item in pairs(value) do
        pairsOut[#pairsOut + 1] = quote(key, checkpoint) .. ":" .. encode(item, checkpoint)
    end
    table.sort(pairsOut)
    return "{" .. table.concat(pairsOut, ",") .. "}"
end

local EQUIPMENT_SLOTS = {
    { "HEAD", INVSLOT_HEAD }, { "NECK", INVSLOT_NECK }, { "SHOULDER", INVSLOT_SHOULDER },
    { "BACK", INVSLOT_BACK }, { "CHEST", INVSLOT_CHEST }, { "WRIST", INVSLOT_WRIST },
    { "HANDS", INVSLOT_HAND }, { "WAIST", INVSLOT_WAIST }, { "LEGS", INVSLOT_LEGS },
    { "FEET", INVSLOT_FEET }, { "FINGER_1", INVSLOT_FINGER1 }, { "FINGER_2", INVSLOT_FINGER2 },
    { "TRINKET_1", INVSLOT_TRINKET1 }, { "TRINKET_2", INVSLOT_TRINKET2 },
    { "MAIN_HAND", INVSLOT_MAINHAND }, { "OFF_HAND", INVSLOT_OFFHAND },
    { "RANGED", INVSLOT_RANGED },
}

local function clientProvenance()
    local client = {}
    if type(WOW_PROJECT_ID) == "number" then client.projectID = WOW_PROJECT_ID end
    if GetBuildInfo then
        local ok, version, build, _, tocVersion = pcall(GetBuildInfo)
        if ok then
            if type(version) == "string" and version ~= "" then client.version = version end
            if type(build) == "string" and build ~= "" then client.build = build end
            if type(tocVersion) == "number" then client.tocVersion = tocVersion end
        end
    end
    return next(client) and client or nil
end

local function character()
    local name, realm = UnitFullName("player")
    local _, class = UnitClass("player")
    -- Forever currently has no Retail specialization or item-level globals.
    -- Character identity remains useful, so omit only those unavailable fields
    -- instead of making the entire exporter unusable on that client.
    local specIndex = GetSpecialization and GetSpecialization() or nil
    local specID = specIndex and GetSpecializationInfo and GetSpecializationInfo(specIndex) or nil
    local overall, equipped
    -- Forever exposes this Retail-named API but currently returns placeholder
    -- values for low-level characters. Do not present them as actual gear data.
    if not ns.IsForeverClient() and GetAverageItemLevel then overall, equipped = GetAverageItemLevel() end
    return {
        name = name,
        realm = realm or GetRealmName(),
        region = GetCurrentRegion and GetCurrentRegion() or nil,
        class = class,
        level = UnitLevel("player"),
        specID = specID,
        equippedItemLevel = equipped,
        overallItemLevel = overall,
    }
end

local function equipment()
    local result = {}
    for _, descriptor in ipairs(EQUIPMENT_SLOTS) do
        local slot, inventorySlot = descriptor[1], descriptor[2]
        local link = GetInventoryItemLink("player", inventorySlot)
        if link then
            local itemID = C_Item.GetItemInfoInstant(link)
            result[#result + 1] = { slot = slot, itemID = itemID, link = link }
        end
    end
    return result
end

local function addIfPresent(target, key, value)
    if value ~= nil then target[key] = value end
end

local function addNonEmptyString(target, key, value)
    if type(value) == "string" and value ~= "" then target[key] = value end
end

local function itemDetails(link, containerInfo)
    local itemID, itemType, itemSubType, inventoryType, iconFileID, classID, subclassID = C_Item.GetItemInfoInstant(link)
    local value = {
        itemID = containerInfo.itemID or itemID,
        link = link,
        itemType = itemType,
        itemSubType = itemSubType,
        inventoryType = inventoryType,
        iconFileID = containerInfo.iconFileID or iconFileID,
        classID = classID,
        subclassID = subclassID,
        stackCount = containerInfo.stackCount,
        isBound = containerInfo.isBound,
    }
    if value.itemType == "" then value.itemType = nil end
    if value.itemSubType == "" then value.itemSubType = nil end
    if value.inventoryType == "" then value.inventoryType = nil end
    addNonEmptyString(value, "name", containerInfo.itemName)
    addIfPresent(value, "quality", containerInfo.quality)
    local canEquip = value.inventoryType ~= nil

    if C_Item.GetItemInfo then
        local ok, name, _, quality, baseItemLevel, requiredLevel, _, _, _, _, _, sellPrice,
            cachedClassID, cachedSubclassID, bindType, expansionID, setID, isCraftingReagent = pcall(C_Item.GetItemInfo, link)
        if ok then
            addNonEmptyString(value, "name", name)
            addIfPresent(value, "quality", quality)
            addIfPresent(value, "baseItemLevel", baseItemLevel)
            addIfPresent(value, "requiredLevel", requiredLevel)
            addIfPresent(value, "sellPrice", sellPrice)
            addIfPresent(value, "classID", cachedClassID)
            addIfPresent(value, "subclassID", cachedSubclassID)
            addIfPresent(value, "bindType", bindType)
            addIfPresent(value, "expansionID", expansionID)
            addIfPresent(value, "setID", setID)
            -- The Retail client has returned non-boolean placeholders here for
            -- uncached items. Do not let one odd reagent flag reject the whole
            -- otherwise-valid export on the website.
            if type(isCraftingReagent) == "boolean" then
                value.isCraftingReagent = isCraftingReagent
            end
        end
    end

    if canEquip and C_Item.GetDetailedItemLevelInfo then
        local ok, itemLevel = pcall(C_Item.GetDetailedItemLevelInfo, link)
        if ok then addIfPresent(value, "itemLevel", itemLevel) end
    end

    if canEquip and C_Item.GetItemStats then
        local ok, itemStats = pcall(C_Item.GetItemStats, link)
        if ok and type(itemStats) == "table" then
            local stats = {}
            for stat, amount in pairs(itemStats) do
                if type(stat) == "string" and type(amount) == "number" then stats[stat] = amount end
            end
            if next(stats) then value.stats = stats end
        end
    end

    if canEquip and C_Item.GetItemGem then
        local gems = {}
        for socket = 1, 4 do
            local ok, gemName, gemLink = pcall(C_Item.GetItemGem, link, socket)
            if ok and gemLink then
                local gemID = C_Item.GetItemInfoInstant(gemLink)
                local gem = { socket = socket, itemID = gemID, link = gemLink }
                addNonEmptyString(gem, "name", gemName)
                gems[#gems + 1] = gem
            end
        end
        if #gems > 0 then value.gems = gems end
    end

    return value
end

local function bagEquipment(checkpoint)
    local result = {}
    if not C_Container or not C_Container.GetContainerNumSlots or not C_Container.GetContainerItemInfo then return result end

    local bagIDs, seenBags = {}, {}
    local function addBag(bag)
        if type(bag) == "number" and not seenBags[bag] then
            seenBags[bag] = true
            bagIDs[#bagIDs + 1] = bag
        end
    end

    addBag(Enum and Enum.BagIndex and Enum.BagIndex.Backpack or 0)
    for bag = 1, (NUM_BAG_SLOTS or 4) do addBag(bag) end
    addBag(Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5)

    for _, bag in ipairs(bagIDs) do
        local slotsOK, slotCount = pcall(C_Container.GetContainerNumSlots, bag)
        if slotsOK and type(slotCount) == "number" then
            for slot = 1, slotCount do
                if checkpoint then checkpoint() end
                local infoOK, containerInfo = pcall(C_Container.GetContainerItemInfo, bag, slot)
                if infoOK and containerInfo then
                    local link = containerInfo.hyperlink
                    if not link and C_Container.GetContainerItemLink then
                        local linkOK, itemLink = pcall(C_Container.GetContainerItemLink, bag, slot)
                        if linkOK then link = itemLink end
                    end
                    if link then
                        local item = itemDetails(link, containerInfo)
                        item.bag = bag
                        item.slot = slot

                        if item.inventoryType and C_Container.GetContainerItemDurability then
                            local durabilityOK, current, maximum = pcall(C_Container.GetContainerItemDurability, bag, slot)
                            if durabilityOK and current ~= nil and maximum ~= nil then
                                item.durability = { current = current, maximum = maximum }
                            end
                        end
                        if item.inventoryType and C_Container.GetContainerItemEquipmentSetInfo then
                            local setOK, inSet, setList = pcall(C_Container.GetContainerItemEquipmentSetInfo, bag, slot)
                            if setOK and inSet then addIfPresent(item, "equipmentSets", setList) end
                        end

                        result[#result + 1] = item
                    end
                end
            end
        end
    end
    return result
end

local function readTalentValue(value, kind)
    if not (issecretvalue and issecretvalue(value)) and type(value) == kind then return value end
end

local function callTalentAPI(kind, api, ...)
    if not api then return nil end
    local ok, result = pcall(api, ...)
    if ok then return readTalentValue(result, kind) end
end

local function foreverTalentEntry(configID, node, treeID, nodeID, rank)
    local activeEntry = readTalentValue(node.activeEntry, "table")
    local entryID = activeEntry and readTalentValue(activeEntry.entryID, "number")
    local entryIDs = readTalentValue(node.entryIDsWithCommittedRanks, "table")
    if not entryID and entryIDs and #entryIDs == 1 then
        entryID = readTalentValue(entryIDs[1], "number")
    end
    entryIDs = readTalentValue(node.entryIDs, "table")
    if not entryID and entryIDs and #entryIDs == 1 then
        entryID = readTalentValue(entryIDs[1], "number")
    end
    if not entryID then return nil end
    local entry = callTalentAPI("table", C_Traits.GetEntryInfo, configID, entryID)
    local definitionID = entry and readTalentValue(entry.definitionID, "number")
    local definition = definitionID and callTalentAPI("table", C_Traits.GetDefinitionInfo, definitionID)
    local spellID = definition and readTalentValue(definition.spellID, "number")
    local name = definition and readTalentValue(definition.overrideName, "string")
    if (not name or name == "") and spellID and C_Spell then
        name = callTalentAPI("string", C_Spell.GetSpellName, spellID)
    end
    return {
        treeID = treeID, nodeID = nodeID, entryID = entryID,
        rank = rank, spellID = spellID, name = name ~= "" and name or nil,
    }
end

local function foreverTalentRanks(configID, activeSpecGroup)
    local config = callTalentAPI("table", C_Traits.GetConfigInfo, configID)
    local treeIDs = config and readTalentValue(config.treeIDs, "table")
    if not treeIDs then return nil end
    local entries, partial = {}, false
    local readNodes = 0
    for _, treeID in ipairs(treeIDs) do
        local nodeIDs = readTalentValue(treeID, "number") and callTalentAPI("table", C_Traits.GetTreeNodes, treeID)
        if not nodeIDs or #nodeIDs == 0 then partial = true end
        for _, nodeID in ipairs(nodeIDs or {}) do
            local node = readTalentValue(nodeID, "number") and callTalentAPI("table", C_Traits.GetNodeInfo, configID, nodeID)
            local rank = node and readTalentValue(node.activeRank, "number")
            if rank == 0 then
                readNodes = readNodes + 1
            elseif rank and rank > 0 then
                local entry = foreverTalentEntry(configID, node, treeID, nodeID, rank)
                if entry then
                    entries[#entries + 1] = entry
                    readNodes = readNodes + 1
                else
                    partial = true
                end
            else
                partial = true
            end
        end
    end
    if readNodes == 0 or (partial and #entries == 0) then return nil end
    return { activeSpecGroup = activeSpecGroup, entries = entries, partial = partial or nil }
end

local function talentExport()
    if not C_Traits then return nil end
    local configID, activeSpecGroup
    if ns.IsForeverClient() then
        -- Match the Forever talent window's active group independently of its displayed tab.
        local spec = C_SpecializationInfo
        activeSpecGroup = spec and callTalentAPI("number", spec.GetActiveSpecGroup)
        if not activeSpecGroup or activeSpecGroup < 1 then return nil end
        configID = callTalentAPI("number", spec.GetCombatConfigIDForSpecGroup, activeSpecGroup)
    elseif callTalentAPI("number", GetSpecialization) and C_ClassTalents then
        configID = callTalentAPI("number", C_ClassTalents.GetActiveConfigID)
    end
    if not configID or configID < 1 then return nil end
    local importString = callTalentAPI("string", C_Traits.GenerateImportString, configID)
    if importString and importString:find("%S") then return { importString = importString } end
    if activeSpecGroup then return foreverTalentRanks(configID, activeSpecGroup) end
end

local function currentSpellbook()
    local snapshot = {
        available = false,
        capturedAt = time(),
        scope = "current_character_active_specialization",
        spells = {},
        truncated = false,
    }
    if not C_SpellBook or not C_SpellBook.GetNumSpellBookSkillLines
        or not C_SpellBook.GetSpellBookSkillLineInfo or not C_SpellBook.GetSpellBookItemInfo then
        snapshot.reason = "The Retail spellbook API is unavailable in this client."
        return snapshot
    end

    local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
    if bank == nil then
        snapshot.reason = "The player spellbook could not be identified in this client."
        return snapshot
    end

    local countOK, skillLineCount = pcall(C_SpellBook.GetNumSpellBookSkillLines)
    if not countOK or type(skillLineCount) ~= "number" then
        snapshot.reason = "The current character spellbook could not be read."
        return snapshot
    end

    snapshot.available = true
    local seen = {}
    local maximumSpells = 2048
    local spellItemType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    local flyoutItemType = Enum and Enum.SpellBookItemType and Enum.SpellBookItemType.Flyout

    local function spellName(spellID, fallback)
        if type(fallback) == "string" and fallback ~= "" then return fallback end
        if C_Spell and C_Spell.GetSpellName then
            local ok, name = pcall(C_Spell.GetSpellName, spellID)
            if ok and type(name) == "string" and name ~= "" then return name end
        end
        return nil
    end

    local function addSpell(spellID, name, passive, skillLine, source, offSpec)
        if type(spellID) ~= "number" or spellID <= 0 or seen[spellID] then return end
        name = spellName(spellID, name)
        if not name then return end
        if #snapshot.spells >= maximumSpells then snapshot.truncated = true return end
        seen[spellID] = true
        snapshot.spells[#snapshot.spells + 1] = {
            spellID = spellID,
            name = name,
            isPassive = passive == true,
            isOffSpec = offSpec == true,
            skillLine = skillLine,
            source = source,
        }
    end

    local lineLimit = math.min(skillLineCount, 128)
    if skillLineCount > lineLimit then snapshot.truncated = true end
    for lineIndex = 1, lineLimit do
        local lineOK, lineInfo = pcall(C_SpellBook.GetSpellBookSkillLineInfo, lineIndex)
        if lineOK and type(lineInfo) == "table" then
            local offset = tonumber(lineInfo.itemIndexOffset)
            local itemCount = tonumber(lineInfo.numSpellBookItems)
            if offset and itemCount and itemCount > 0 then
                local itemLimit = math.min(itemCount, 1024)
                if itemCount > itemLimit then snapshot.truncated = true end
                for itemOffset = 1, itemLimit do
                    local itemIndex = offset + itemOffset
                    local itemOK, itemInfo = pcall(C_SpellBook.GetSpellBookItemInfo, itemIndex, bank)
                    if itemOK and type(itemInfo) == "table" then
                        local isSpell = spellItemType == nil and type(itemInfo.spellID) == "number"
                            or itemInfo.itemType == spellItemType
                        if isSpell then
                            addSpell(itemInfo.spellID, itemInfo.name, itemInfo.isPassive,
                                lineInfo.name, "spellbook", itemInfo.isOffSpec)
                        end

                        local isFlyout = flyoutItemType ~= nil and itemInfo.itemType == flyoutItemType
                        if isFlyout and type(itemInfo.actionID) == "number"
                            and type(GetFlyoutInfo) == "function" and type(GetFlyoutSlotInfo) == "function" then
                            local flyoutOK, _, _, slotCount = pcall(GetFlyoutInfo, itemInfo.actionID)
                            if flyoutOK and type(slotCount) == "number" then
                                for slot = 1, math.min(slotCount, 128) do
                                    local slotOK, spellID, overrideSpellID, isKnown, name = pcall(GetFlyoutSlotInfo, itemInfo.actionID, slot)
                                    if slotOK and isKnown == true then
                                        local effectiveSpellID = type(overrideSpellID) == "number" and overrideSpellID > 0 and overrideSpellID or spellID
                                        addSpell(effectiveSpellID, name, false, lineInfo.name, "flyout", false)
                                    end
                                end
                                if slotCount > 128 then snapshot.truncated = true end
                            end
                        end
                    end
                end
            end
        end
    end
    table.sort(snapshot.spells, function(a, b)
        return a.name == b.name and a.spellID < b.spellID or a.name < b.name
    end)
    return snapshot
end

local function reward(rewardInfo)
    local value = { type = rewardInfo.type, id = rewardInfo.id, quantity = rewardInfo.quantity }
    if rewardInfo.itemDBID and C_WeeklyRewards and C_WeeklyRewards.GetItemHyperlink then
        value.link = C_WeeklyRewards.GetItemHyperlink(rewardInfo.itemDBID)
    end
    return value
end

local function weeklyRewardValue(method)
    local getter = C_WeeklyRewards and C_WeeklyRewards[method]
    if not getter then return nil end
    local ok, value = pcall(getter)
    if not ok then return nil end
    return value
end

local function vault()
    local snapshot = {
        capturedAt = time(),
        nextResetSeconds = GetQuestResetTime and GetQuestResetTime() or nil,
        currentPeriod = weeklyRewardValue("AreRewardsForCurrentRewardPeriod"),
        hasAvailableRewards = weeklyRewardValue("HasAvailableRewards"),
        hasGeneratedRewards = weeklyRewardValue("HasGeneratedRewards"),
        activities = {},
    }
    if not C_WeeklyRewards or not C_WeeklyRewards.GetActivities then return snapshot end
    for _, activity in ipairs(C_WeeklyRewards.GetActivities() or {}) do
        local item = {
            type = activity.type, index = activity.index, id = activity.id,
            threshold = activity.threshold, progress = activity.progress,
            activityTierID = activity.activityTierID, level = activity.level,
            claimID = activity.claimID, raidString = activity.raidString, rewards = {},
        }
        for _, rewardInfo in ipairs(activity.rewards or {}) do item.rewards[#item.rewards + 1] = reward(rewardInfo) end
        snapshot.activities[#snapshot.activities + 1] = item
    end
    if C_WeeklyRewards.GetNumCompletedDungeonRuns then
        local heroic, mythic, mythicPlus = C_WeeklyRewards.GetNumCompletedDungeonRuns()
        snapshot.dungeonRuns = { heroic = heroic, mythic = mythic, mythicPlus = mythicPlus }
    end
    return snapshot
end

-- Currencies under a collapsed heading aren't listed, so open each one, read
-- the list, and close it again. This must finish within one frame: rows move as
-- headings open, and the currency window shouldn't be seen changing.
local function currencyIDs()
    if not C_CurrencyInfo or not C_CurrencyInfo.GetCurrencyListSize or not C_CurrencyInfo.GetCurrencyListInfo
        or not C_CurrencyInfo.GetCurrencyInfo then
        return nil, "The Retail currency API is unavailable in this client."
    end
    local ids, seen, opened = {}, {}, {}
    local sizeOK, size = pcall(C_CurrencyInfo.GetCurrencyListSize)
    if not sizeOK or type(size) ~= "number" then return nil, "The current currency list could not be read." end
    local index = 1
    while index <= size and index <= 1024 do
        local listOK, listed = pcall(C_CurrencyInfo.GetCurrencyListInfo, index)
        if listOK and listed then
            if listed.isHeader then
                if listed.isHeaderExpanded == false and C_CurrencyInfo.ExpandCurrencyList
                    and pcall(C_CurrencyInfo.ExpandCurrencyList, index, true) then
                    opened[#opened + 1] = index
                    local grownOK, grown = pcall(C_CurrencyInfo.GetCurrencyListSize)
                    if grownOK and type(grown) == "number" then size = grown end
                end
            elseif type(listed.currencyID) == "number" and not seen[listed.currencyID] then
                seen[listed.currencyID] = true
                ids[#ids + 1] = listed.currencyID
            end
        end
        index = index + 1
    end
    for position = #opened, 1, -1 do pcall(C_CurrencyInfo.ExpandCurrencyList, opened[position], false) end
    return ids
end

local function currencyCaps(ids, checkpoint)
    local result = {}
    for _, currencyID in ipairs(ids or {}) do
        if checkpoint then checkpoint() end
        local infoOK, info = pcall(C_CurrencyInfo.GetCurrencyInfo, currencyID)
        if infoOK and info and (info.maxQuantity and info.maxQuantity > 0 or info.maxWeeklyQuantity and info.maxWeeklyQuantity > 0 or info.useTotalEarnedForMaxQty) then
            result[#result + 1] = {
                currencyID = currencyID, name = info.name, quantity = info.quantity,
                iconFileID = info.iconFileID, maxQuantity = info.maxQuantity,
                maxWeeklyQuantity = info.maxWeeklyQuantity,
                quantityEarnedThisWeek = info.quantityEarnedThisWeek,
                totalEarned = info.totalEarned, canEarnPerWeek = info.canEarnPerWeek,
                useTotalEarnedForMaxQty = info.useTotalEarnedForMaxQty,
                isAccountWide = info.isAccountWide, isAccountTransferable = info.isAccountTransferable,
            }
        end
    end
    table.sort(result, function(a, b) return (a.name or "") < (b.name or "") end)
    return result
end

local function currencies(ids, reason, checkpoint)
    local snapshot = { available = ids ~= nil, capturedAt = time(), entries = {}, truncated = false, reason = reason }
    if not ids then return snapshot end
    snapshot.truncated = #ids > 256
    for index = 1, math.min(#ids, 256) do
        if checkpoint then checkpoint() end
        local infoOK, info = pcall(C_CurrencyInfo.GetCurrencyInfo, ids[index])
        if infoOK and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
            snapshot.entries[#snapshot.entries + 1] = {
                currencyID = ids[index], name = info.name, quantity = info.quantity,
                iconFileID = info.iconFileID, quality = info.quality,
                isAccountWide = info.isAccountWide, isAccountTransferable = info.isAccountTransferable,
            }
        end
    end
    table.sort(snapshot.entries, function(a, b) return a.name < b.name end)
    return snapshot
end

local function reputations(checkpoint)
    local snapshot = { available = false, capturedAt = time(), entries = {}, truncated = false }
    if not C_Reputation or not C_Reputation.GetNumFactions or not C_Reputation.GetFactionDataByIndex then
        snapshot.reason = "The Retail reputation API is unavailable in this client."
        return snapshot
    end
    local sizeOK, size = pcall(C_Reputation.GetNumFactions)
    if not sizeOK or type(size) ~= "number" then
        snapshot.reason = "The current reputation list could not be read."
        return snapshot
    end
    snapshot.available = true
    local seen, limit = {}, math.min(size, 256)
    snapshot.truncated = size > limit
    for index = 1, limit do
        if checkpoint then checkpoint() end
        local infoOK, info = pcall(C_Reputation.GetFactionDataByIndex, index)
        local factionID = infoOK and info and info.factionID
        if type(factionID) == "number" and not info.isHeader and not seen[factionID]
            and type(info.name) == "string" and info.name ~= "" then
            seen[factionID] = true
            local entry = {
                factionID = factionID, name = info.name, reaction = info.reaction,
                currentStanding = info.currentStanding,
                currentReactionThreshold = info.currentReactionThreshold,
                nextReactionThreshold = info.nextReactionThreshold,
                isWatched = info.isWatched,
            }
            if C_Reputation.IsMajorFaction then
                local majorOK, isMajor = pcall(C_Reputation.IsMajorFaction, factionID)
                if majorOK then entry.isMajorFaction = isMajor end
            end
            snapshot.entries[#snapshot.entries + 1] = entry
        end
    end
    table.sort(snapshot.entries, function(a, b) return a.name < b.name end)
    return snapshot
end

local function questLog(checkpoint)
    local snapshot = { available = false, capturedAt = time(), entries = {}, truncated = false }
    if not C_QuestLog or not C_QuestLog.GetNumQuestLogEntries or not C_QuestLog.GetInfo then
        snapshot.reason = "The Retail quest log API is unavailable in this client."
        return snapshot
    end

    local countOK, shownEntries, questCount = pcall(C_QuestLog.GetNumQuestLogEntries)
    if not countOK or type(shownEntries) ~= "number" then
        snapshot.reason = "The current quest log could not be read."
        return snapshot
    end

    snapshot.available = true
    snapshot.totalQuests = type(questCount) == "number" and questCount or nil
    local limit = math.min(shownEntries, 256)
    snapshot.truncated = shownEntries > limit
    local seen = {}
    for index = 1, limit do
        if checkpoint then checkpoint() end
        local infoOK, info = pcall(C_QuestLog.GetInfo, index)
        if infoOK and type(info) == "table" and not info.isHeader
            and type(info.questID) == "number" and info.questID > 0
            and type(info.title) == "string" and info.title ~= "" and not seen[info.questID] then
            seen[info.questID] = true
            local quest = {
                questID = info.questID, logIndex = index, title = info.title,
                level = info.level, difficultyLevel = info.difficultyLevel,
                suggestedGroup = info.suggestedGroup, frequency = info.frequency,
                campaignID = info.campaignID, questClassification = info.questClassification,
                isTask = info.isTask, isBounty = info.isBounty, isStory = info.isStory,
                isHidden = info.isHidden, isAutoComplete = info.isAutoComplete,
                objectives = {},
            }

            if C_QuestLog.IsComplete then
                local ok, value = pcall(C_QuestLog.IsComplete, info.questID)
                if ok and type(value) == "boolean" then quest.isComplete = value end
            end
            if C_QuestLog.IsFailed then
                local ok, value = pcall(C_QuestLog.IsFailed, info.questID)
                if ok and type(value) == "boolean" then quest.isFailed = value end
            end
            if C_QuestLog.GetQuestWatchType then
                local ok, value = pcall(C_QuestLog.GetQuestWatchType, info.questID)
                if ok and type(value) == "number" then quest.watchType = value end
            end
            if C_QuestLog.GetQuestObjectives then
                local ok, objectives = pcall(C_QuestLog.GetQuestObjectives, info.questID)
                if ok and type(objectives) == "table" then
                    for objectiveIndex, objective in ipairs(objectives) do
                        if objectiveIndex > 64 then break end
                        if type(objective) == "table" and type(objective.text) == "string" and objective.text ~= "" then
                            quest.objectives[#quest.objectives + 1] = {
                                text = objective.text, type = objective.type,
                                finished = objective.finished,
                                numFulfilled = objective.numFulfilled,
                                numRequired = objective.numRequired,
                                objectiveType = objective.objectiveType,
                            }
                        end
                    end
                end
            end
            if C_QuestLog.GetQuestTagInfo then
                local ok, tag = pcall(C_QuestLog.GetQuestTagInfo, info.questID)
                if ok and type(tag) == "table" and type(tag.tagName) == "string" then
                    quest.tag = {
                        name = tag.tagName, id = tag.tagID,
                        worldQuestType = tag.worldQuestType, quality = tag.quality,
                        tradeskillLineID = tag.tradeskillLineID,
                        isElite = tag.isElite, displayExpiration = tag.displayExpiration,
                    }
                end
            end
            if C_QuestLog.GetNextWaypoint then
                local ok, mapID, x, y = pcall(C_QuestLog.GetNextWaypoint, info.questID)
                if ok and type(mapID) == "number" and type(x) == "number" and type(y) == "number" then
                    quest.waypoint = { mapID = mapID, x = x, y = y }
                end
            end
            if C_QuestLog.GetTimeAllowed then
                local ok, totalTime, elapsedTime = pcall(C_QuestLog.GetTimeAllowed, info.questID)
                if ok and type(totalTime) == "number" and type(elapsedTime) == "number" then
                    quest.timer = { totalSeconds = totalTime, elapsedSeconds = elapsedTime }
                end
            end
            snapshot.entries[#snapshot.entries + 1] = quest
        end
    end
    return snapshot
end

local CATEGORY_ORDER = {
    "equipment", "bagItems", "bank", "warbandBank", "guildBank", "voidStorage", "currentSpellbook", "talents", "vault", "currencyCaps", "currencies", "reputations",
    "decorInventory", "questLog", "questHistory", "professionRecipes", "achievements",
}

local STORAGE_CATEGORIES = { bank = true, warbandBank = true, guildBank = true, voidStorage = true }

local CATEGORY_FIELDS = {
    bank = "bank", warbandBank = "warbandBank", guildBank = "guildBank", voidStorage = "voidStorage",
    equipment = "equipment", bagItems = "bagEquipment", currentSpellbook = "currentSpellbook", talents = "talents",
    vault = "vault", currencyCaps = "currencyCaps", currencies = "currencies", reputations = "reputations",
    decorInventory = "decorInventory", questLog = "questLog", questHistory = "questHistory",
    professionRecipes = "professionRecipes",
    achievements = "achievements",
}

local CATEGORY_TITLES = {
    bank = "Character bank", warbandBank = "Warband Bank", guildBank = "Guild bank", voidStorage = "Void storage",
    equipment = "Equipped gear", bagItems = "Bag items", currentSpellbook = "Current spellbook", talents = "Active talents",
    vault = "Great Vault", currencyCaps = "Currency caps", currencies = "Current currencies", reputations = "Current reputations",
    decorInventory = "Housing decor inventory", questLog = "Current quest log", questHistory = "Quest history",
    professionRecipes = "Learned recipes and techniques",
    achievements = "Achievements",
}

function ns.GetAutomaticExportCategories()
    local categories = {}
    for _, key in ipairs(CATEGORY_ORDER) do
        if key ~= "achievements" and ns.IsExportSupported(key) then
            categories[#categories + 1] = { key = key, title = CATEGORY_TITLES[key] }
        end
    end
    return categories
end

local function selectedOptions(options, defaultEnabled)
    local selected = {}
    options = options or ns.GetExportOptions()
    for _, category in ipairs(CATEGORY_ORDER) do
        selected[category] = ns.IsExportSupported(category)
            and (options[category] == true or (defaultEnabled ~= false and options[category] ~= false))
        if category == "achievements" or category == "questHistory" then selected[category] = options[category] == true end
    end
    return selected
end

-- checkpoint is optional: automated exports pass one that yields between items
-- and categories. Never call it inside a pcall; Lua 5.1 can't yield across one.
function ns.BuildSnapshot(options, defaultEnabled, checkpoint)
    checkpoint = checkpoint or function() end
    local selected = selectedOptions(options, defaultEnabled)
    local snapshot = {
        format = 3,
        addonVersion = ns.GetMetadata and ns.GetMetadata("Version") or ns.VERSION,
        capturedAt = time(),
        character = character(),
        exportOptions = selected,
    }
    local client = clientProvenance()
    if client then snapshot.client = client end
    if selected.equipment then snapshot.equipment = equipment() end
    checkpoint()
    if selected.bagItems then snapshot.bagEquipment = bagEquipment(checkpoint) end
    for category in pairs(STORAGE_CATEGORIES) do
        if selected[category] then
            checkpoint(true)
            snapshot[category] = ns.GetStorage and ns.GetStorage(category)
                or { available = false, entries = {}, reason = "Storage collection is unavailable." }
        end
    end
    checkpoint(true)
    if selected.currentSpellbook then snapshot.currentSpellbook = currentSpellbook() end
    if selected.talents then
        snapshot.talents = talentExport()
    end
    checkpoint(true)
    if selected.vault then snapshot.vault = vault() end
    if selected.currencyCaps or selected.currencies then
        local ids, reason = currencyIDs()
        if selected.currencyCaps then snapshot.currencyCaps = currencyCaps(ids, checkpoint) end
        if selected.currencies then snapshot.currencies = currencies(ids, reason, checkpoint) end
    end
    if selected.reputations then snapshot.reputations = reputations(checkpoint) end
    if selected.decorInventory then snapshot.decorInventory = ns.GetDecorInventory() end
    if selected.questLog then snapshot.questLog = questLog(checkpoint) end
    checkpoint(true)
    if selected.professionRecipes then snapshot.professionRecipes = ns.GetProfessionRecipes() end
    if selected.achievements then snapshot.achievements = ns.GetAchievements() end
    if selected.questHistory then
        -- A delay means it's retrying and needs the game to catch up first.
        snapshot.questHistory = ns.GetQuestHistory(function(_, _, delay) checkpoint(delay ~= nil, delay) end)
    end
    return snapshot
end

function ns.BuildCompleteSnapshot()
    local all = {}
    for _, category in ipairs(CATEGORY_ORDER) do all[category] = true end
    -- Achievement collection is opt-in and batched by the chooser. Opening
    -- the chooser must not scan the complete achievement tree.
    all.achievements = false
    all.questHistory = false
    return ns.BuildSnapshot(all)
end

function ns.SelectSnapshot(snapshot, options)
    local selected = selectedOptions(options)
    local result = {
        format = snapshot.format,
        addonVersion = snapshot.addonVersion,
        capturedAt = snapshot.capturedAt,
        character = snapshot.character,
        exportOptions = selected,
    }
    if snapshot.client then result.client = snapshot.client end
    for _, category in ipairs(CATEGORY_ORDER) do
        if selected[category] then
            local field = CATEGORY_FIELDS[category]
            result[field] = snapshot[field]
        end
    end
    return result
end

local function countRecipes(professionRecipes)
    local total = 0
    for _, profession in ipairs((professionRecipes and professionRecipes.professions) or {}) do
        total = total + #(profession.recipes or {})
    end
    return total
end

local function countTalents(talents)
    if not talents then return 0 end
    if talents.importString then return 1 end
    return #(talents.entries or {})
end

function ns.FormatExportSummary(snapshot)
    local options = snapshot.exportOptions or {}
    local parts = {}
    local function add(label, enabled, count, unavailable)
        if not enabled then
            parts[#parts + 1] = label .. " omitted"
        elseif unavailable then
            parts[#parts + 1] = label .. " unavailable"
        else
            parts[#parts + 1] = label .. " " .. ns.FormatCount(count or 0)
        end
    end
    add("equipped", options.equipment, #(snapshot.equipment or {}))
    add("bag items", options.bagItems, #(snapshot.bagEquipment or {}))
    for _, category in ipairs({ "bank", "warbandBank", "guildBank", "voidStorage" }) do
        local storage = snapshot[category]
        add(CATEGORY_TITLES[category], options[category], storage and #(storage.entries or {}) or 0,
            not storage or storage.available == false)
    end
    local spellbook = snapshot.currentSpellbook
    add("current spells", options.currentSpellbook, spellbook and #(spellbook.spells or {}) or 0, spellbook and spellbook.available == false)
    add("talents", options.talents, countTalents(snapshot.talents), not snapshot.talents)
    add("Vault activities", options.vault, snapshot.vault and #(snapshot.vault.activities or {}) or 0)
    add("currency caps", options.currencyCaps, #(snapshot.currencyCaps or {}))
    local currentCurrencies = snapshot.currencies
    add("currencies", options.currencies, currentCurrencies and #(currentCurrencies.entries or {}) or 0, currentCurrencies and currentCurrencies.available == false)
    local currentReputations = snapshot.reputations
    add("reputations", options.reputations, currentReputations and #(currentReputations.entries or {}) or 0, currentReputations and currentReputations.available == false)
    local decor = snapshot.decorInventory
    add("decor", options.decorInventory, decor and #(decor.packedItems or decor.items or {}) or 0, decor and decor.available == false)
    local quests = snapshot.questLog
    add("quests", options.questLog, quests and #(quests.entries or {}) or 0, quests and quests.available == false)
    local history = snapshot.questHistory
    add("completed quests", options.questHistory, history and #history.entries or 0, not history or history.available == false)
    local recipes = snapshot.professionRecipes
    add("profession entries", options.professionRecipes, countRecipes(recipes), recipes and recipes.available == false)
    local achievements = snapshot.achievements
    add("achievements", options.achievements, achievements and #achievements.entries or 0, not achievements or achievements.available == false)
    return "exported — " .. table.concat(parts, "; ")
end

local function plain(value)
    if value == nil then return nil end
    local text = tostring(value)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    text = text:gsub("|A:.-|a", ""):gsub("|T.-|t", "")
    text = text:gsub("[\r\n]+", " ")
    text = text:gsub("%s%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return text
end

local function recordCountText(count)
    return ns.FormatCount(count) .. (count == 1 and " record" or " records")
end

local CLASS_NAMES = {
    DEATHKNIGHT = "Death Knight", DEMONHUNTER = "Demon Hunter", DRUID = "Druid",
    EVOKER = "Evoker", HUNTER = "Hunter", MAGE = "Mage", MONK = "Monk",
    PALADIN = "Paladin", PRIEST = "Priest", ROGUE = "Rogue", SHAMAN = "Shaman",
    WARLOCK = "Warlock", WARRIOR = "Warrior",
}

local function classText(classToken)
    if type(classToken) ~= "string" or classToken == "" then return "Unknown" end
    local localized = type(LOCALIZED_CLASS_NAMES_MALE) == "table" and LOCALIZED_CLASS_NAMES_MALE[classToken]
    if type(localized) ~= "string" or localized == "" then
        localized = type(LOCALIZED_CLASS_NAMES_FEMALE) == "table" and LOCALIZED_CLASS_NAMES_FEMALE[classToken]
    end
    return plain(localized or CLASS_NAMES[classToken] or classToken)
end

local function decimalText(value)
    if type(value) ~= "number" then return tostring(value or "unknown") end
    local text = string.format("%.2f", value)
    return text:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
end

local function countedBlizzardText(value, count)
    local text = tostring(value or "")
    local numericCount = tonumber(count)
    text = text:gsub("%%d", numericCount and tostring(numericCount) or "the required number of")
    local grammarChoice = numericCount == 1 and "%1" or "%2"
    text = text:gsub("|4([^:;]*):([^;]*);", grammarChoice)
    text = text:gsub("|4([^:;]*):([^;]*)$", grammarChoice)
    return plain(text)
end

local function linkName(link)
    return type(link) == "string" and link:match("%[([^%]]+)%]") or nil
end

local function itemString(link)
    return type(link) == "string" and link:match("H(item:[^|]+)|h") or nil
end

local function append(lines, value)
    lines[#lines + 1] = value
end

local function addValue(parts, label, value, isCount)
    if value ~= nil and value ~= "" then
        parts[#parts + 1] = label .. " " .. (isCount and ns.FormatCount(value) or plain(value))
    end
end

local function itemLine(item, location)
    local parts = {}
    local name = item.name or linkName(item.link) or "Unknown item"
    addValue(parts, "item ID", item.itemID)
    addValue(parts, "item level", item.itemLevel or item.baseItemLevel)
    addValue(parts, "quantity", item.stackCount and item.stackCount > 1 and item.stackCount or nil, true)
    addValue(parts, "quality", item.quality)
    addValue(parts, "pet species ID", item.battlePetSpeciesID)
    addValue(parts, "pet level", item.battlePetLevel)
    addValue(parts, "pet quality", item.battlePetBreedQuality)
    addValue(parts, "type", item.itemSubType or item.itemType)
    if item.isBound ~= nil then addValue(parts, "bound", item.isBound and "yes" or "no") end
    addValue(parts, "item string", itemString(item.link))
    return "- " .. plain(location) .. ": " .. plain(name)
        .. (#parts > 0 and " (" .. table.concat(parts, "; ") .. ")" or "")
end

local function categoryCount(snapshot, category)
    if STORAGE_CATEGORIES[category] then return snapshot[category] and #(snapshot[category].entries or {}) or 0 end
    if category == "questHistory" then return snapshot.questHistory and #snapshot.questHistory.entries or 0 end
    if category == "achievements" then return snapshot.achievements and #snapshot.achievements.entries or 0 end
    if category == "equipment" then return #(snapshot.equipment or {}) end
    if category == "bagItems" then return #(snapshot.bagEquipment or {}) end
    if category == "currentSpellbook" then return snapshot.currentSpellbook and #(snapshot.currentSpellbook.spells or {}) or 0 end
    if category == "talents" then return countTalents(snapshot.talents) end
    if category == "vault" then return snapshot.vault and #(snapshot.vault.activities or {}) or 0 end
    if category == "currencyCaps" then return #(snapshot.currencyCaps or {}) end
    if category == "currencies" then return snapshot.currencies and #(snapshot.currencies.entries or {}) or 0 end
    if category == "reputations" then return snapshot.reputations and #(snapshot.reputations.entries or {}) or 0 end
    if category == "decorInventory" then
        local decor = snapshot.decorInventory
        return decor and #(decor.packedItems or decor.items or {}) or 0
    end
    if category == "questLog" then return snapshot.questLog and #(snapshot.questLog.entries or {}) or 0 end
    if category == "professionRecipes" then return countRecipes(snapshot.professionRecipes) end
    return 0
end

local function categoryUnavailable(snapshot, category)
    local field = CATEGORY_FIELDS[category]
    local value = snapshot[field]
    if STORAGE_CATEGORIES[category] then return not value or value.available == false end
    if category == "achievements" or category == "questHistory" then return not value or value.available == false end
    if category == "talents" then return not (value and (value.importString or value.entries)) end
    if category == "vault" then
        return not (value and (value.currentPeriod ~= nil or value.hasAvailableRewards ~= nil
            or value.hasGeneratedRewards ~= nil or value.dungeonRuns or #(value.activities or {}) > 0))
    end
    if category == "currentSpellbook" or category == "currencies" or category == "reputations" or category == "decorInventory" or category == "questLog" or category == "professionRecipes" then
        return value and value.available == false
    end
    return false
end

local function unavailableReason(snapshot, category)
    local value = snapshot[CATEGORY_FIELDS[category]]
    if value and value.reason then return plain(value.reason) end
    if category == "talents" then return "The active talents were not available from the client." end
    if category == "currentSpellbook" then return "The current character spellbook was not available from the client." end
    if category == "currencies" then return "The current currency list was not available from the client." end
    if category == "reputations" then return "The current reputation list was not available from the client." end
    if category == "vault" then return "Great Vault data was not available from the client." end
    return "This category was unavailable when the report was captured."
end

local function boolText(value)
    if value == nil then return nil end
    return value and "yes" or "no"
end

local REACTION_NAMES = {
    [1] = "Hated", [2] = "Hostile", [3] = "Unfriendly", [4] = "Neutral",
    [5] = "Friendly", [6] = "Honored", [7] = "Revered", [8] = "Exalted",
}

local function reactionText(reaction)
    return REACTION_NAMES[reaction] or (reaction and ("reaction " .. tostring(reaction)) or nil)
end

local function capturedTime(value)
    if type(value) == "number" and type(date) == "function" then
        local ok, formatted = pcall(date, "%Y-%m-%d %H:%M:%S", value)
        if ok and type(formatted) == "string" and formatted ~= "" then
            return formatted .. " (local time; Unix " .. tostring(value) .. ")"
        end
    end
    return tostring(value or "unknown") .. " (Unix time)"
end

local function specialisationText(specID)
    if type(specID) == "number" and type(GetSpecializationInfoByID) == "function" then
        local ok, _, name = pcall(GetSpecializationInfoByID, specID)
        if ok and type(name) == "string" and name ~= "" then
            return plain(name) .. " (ID " .. tostring(specID) .. ")"
        end
    end
    return specID and ("ID " .. tostring(specID)) or "unknown"
end

local buildSection

-- The chooser measures every AI section on each refresh. Captured category
-- tables are not modified afterwards, so reuse each rendered section until
-- the chooser drops that capture.
local sectionCache = setmetatable({}, { __mode = "k" })

local function reportSection(snapshot, category)
    local value = snapshot[CATEGORY_FIELDS[category]]
    if type(value) ~= "table" then return buildSection(snapshot, category) end
    local cached = sectionCache[value]
    if not cached then
        cached = buildSection(snapshot, category)
        sectionCache[value] = cached
    end
    return cached
end

function buildSection(snapshot, category)
    if category == "questHistory" then return ns.QuestHistoryReport(snapshot.questHistory) end
    if category == "achievements" then return ns.AchievementReport(snapshot.achievements) end
    local lines = { "## " .. CATEGORY_TITLES[category], "" }
    if categoryUnavailable(snapshot, category) then
        append(lines, "**Unavailable:** " .. unavailableReason(snapshot, category))
        return table.concat(lines, "\n")
    end

    if STORAGE_CATEGORIES[category] then
        local storage = snapshot[category]
        append(lines, "_Scope: " .. plain(storage.scope) .. ". Saved observations, not a live inventory. Missing items and unobserved tabs stay unknown._")
        append(lines, "- Last observation: " .. capturedTime(storage.capturedAt))
        if storage.guildName then append(lines, "- Guild: " .. plain(storage.guildName)) end
        if storage.partial then append(lines, "- **Partial:** some tabs or slots are unobserved or unavailable.") end
        for _, tab in ipairs(storage.tabs or {}) do
            append(lines, "- Tab " .. tostring(tab.id) .. ": " .. plain(tab.name or "") .. "; " .. plain(tab.status)
                .. (tab.capturedAt and ("; observed " .. capturedTime(tab.capturedAt)) or "")
                .. (tab.reason and ("; " .. plain(tab.reason)) or ""))
        end
        for _, item in ipairs(storage.entries or {}) do
            append(lines, itemLine(item, "Tab/bag " .. tostring(item.tab or item.bag or "?") .. ", slot " .. tostring(item.slot or "?")))
        end
    elseif category == "equipment" then
        for _, item in ipairs(snapshot.equipment or {}) do
            append(lines, itemLine(item, item.slot or "Unknown slot"))
        end
    elseif category == "bagItems" then
        for _, item in ipairs(snapshot.bagEquipment or {}) do
            append(lines, itemLine(item, "Bag " .. tostring(item.bag or "?") .. ", slot " .. tostring(item.slot or "?")))
            if item.stats then
                local stats = {}
                for stat, amount in pairs(item.stats) do stats[#stats + 1] = plain(stat) .. " " .. decimalText(amount) end
                table.sort(stats)
                if #stats > 0 then append(lines, "  - Stats: " .. table.concat(stats, "; ")) end
            end
            for _, gem in ipairs(item.gems or {}) do
                append(lines, "  - Gem " .. tostring(gem.socket or "?") .. ": "
                    .. plain(gem.name or linkName(gem.link) or "Unknown gem")
                    .. (gem.itemID and " (item ID " .. tostring(gem.itemID) .. ")" or ""))
            end
        end
    elseif category == "currentSpellbook" then
        local spellbook = snapshot.currentSpellbook or {}
        append(lines, "_Scope: entries currently exposed in this character's spellbook. The client can expose abilities beyond those currently usable; hidden or unavailable entries may be absent._")
        append(lines, "")
        if spellbook.truncated then append(lines, "- **Truncated:** yes") end
        for _, spell in ipairs(spellbook.spells or {}) do
            local properties = {}
            if spell.isPassive then properties[#properties + 1] = "passive" end
            if spell.isOffSpec then properties[#properties + 1] = "off-spec" end
            addValue(properties, "skill line", spell.skillLine)
            if spell.source == "flyout" then properties[#properties + 1] = "flyout" end
            append(lines, "- " .. plain(spell.name or "Unknown spell")
                .. " (spell ID " .. tostring(spell.spellID or "unknown")
                .. (#properties > 0 and "; " .. table.concat(properties, "; ") or "") .. ")")
        end
    elseif category == "talents" then
        local talents = snapshot.talents
        if talents.importString then
            append(lines, "```text")
            append(lines, plain(talents.importString))
            append(lines, "```")
        else
            append(lines, "_Active Forever talent group " .. talents.activeSpecGroup .. " (rank list)._")
            if talents.partial then
                append(lines, "- Some talent ranks could not be read.")
            elseif #talents.entries == 0 then
                append(lines, "- No active talent ranks.")
            end
            for _, entry in ipairs(talents.entries) do
                local name = entry.name or ("Talent " .. entry.entryID)
                local spell = entry.spellID and (", spell ID " .. entry.spellID) or ""
                append(lines, "- " .. plain(name) .. " (rank " .. entry.rank .. spell .. ")")
            end
        end
    elseif category == "vault" then
        local value = snapshot.vault or {}
        append(lines, "- Current reward period: " .. tostring(boolText(value.currentPeriod) or "unknown"))
        append(lines, "- Rewards available: " .. tostring(boolText(value.hasAvailableRewards) or "unknown"))
        append(lines, "- Generated rewards: " .. tostring(boolText(value.hasGeneratedRewards) or "unknown"))
        if value.nextResetSeconds then append(lines, "- Seconds until reset: " .. ns.FormatCount(value.nextResetSeconds)) end
        if value.dungeonRuns then
            append(lines, "- Dungeon runs: Heroic " .. ns.FormatCount(value.dungeonRuns.heroic or 0)
                .. ", Mythic " .. ns.FormatCount(value.dungeonRuns.mythic or 0)
                .. ", Mythic+ " .. ns.FormatCount(value.dungeonRuns.mythicPlus or 0))
        end
        for _, activity in ipairs(value.activities or {}) do
            local parts = {}
            addValue(parts, "type", activity.type)
            addValue(parts, "index", activity.index)
            addValue(parts, "activity ID", activity.id)
            if activity.progress ~= nil or activity.threshold ~= nil then
                parts[#parts + 1] = "progress " .. ns.FormatCount(activity.progress or "?") .. "/" .. ns.FormatCount(activity.threshold or "?")
            end
            addValue(parts, "level", activity.level)
            addValue(parts, "tier ID", activity.activityTierID)
            addValue(parts, "raid", countedBlizzardText(activity.raidString, activity.threshold))
            append(lines, "- " .. table.concat(parts, "; "))
            for _, rewardInfo in ipairs(activity.rewards or {}) do
                local rewardParts = {}
                addValue(rewardParts, "type", rewardInfo.type)
                addValue(rewardParts, "ID", rewardInfo.id)
                addValue(rewardParts, "quantity", rewardInfo.quantity, true)
                addValue(rewardParts, "item", linkName(rewardInfo.link))
                addValue(rewardParts, "item string", itemString(rewardInfo.link))
                append(lines, "  - Reward: " .. table.concat(rewardParts, "; "))
            end
        end
    elseif category == "currencyCaps" then
        for _, currency in ipairs(snapshot.currencyCaps or {}) do
            local parts = {}
            addValue(parts, "currency ID", currency.currencyID)
            addValue(parts, "current amount", currency.quantity, true)
            if currency.canEarnPerWeek and currency.maxWeeklyQuantity and currency.maxWeeklyQuantity > 0 then
                addValue(parts, "weekly cap progress", ns.FormatCount(currency.quantityEarnedThisWeek or 0) .. "/" .. ns.FormatCount(currency.maxWeeklyQuantity))
            end
            if currency.useTotalEarnedForMaxQty and currency.maxQuantity and currency.maxQuantity > 0 then
                addValue(parts, "season-cap progress", ns.FormatCount(currency.totalEarned or 0) .. "/" .. ns.FormatCount(currency.maxQuantity))
            elseif currency.maxQuantity and currency.maxQuantity > 0 then
                addValue(parts, "holding cap", currency.maxQuantity, true)
            end
            addValue(parts, "account-wide", boolText(currency.isAccountWide))
            addValue(parts, "transferable", boolText(currency.isAccountTransferable))
            append(lines, "- " .. plain(currency.name or "Unknown currency") .. " (" .. table.concat(parts, "; ") .. ")")
        end
    elseif category == "currencies" then
        for _, currency in ipairs((snapshot.currencies or {}).entries or {}) do
            local parts = { "currency ID " .. tostring(currency.currencyID or "unknown"), "current amount " .. ns.FormatCount(currency.quantity or 0) }
            addValue(parts, "account-wide", boolText(currency.isAccountWide))
            addValue(parts, "transferable", boolText(currency.isAccountTransferable))
            append(lines, "- " .. plain(currency.name or "Unknown currency") .. " (" .. table.concat(parts, "; ") .. ")")
        end
    elseif category == "reputations" then
        for _, reputation in ipairs((snapshot.reputations or {}).entries or {}) do
            local parts = { "faction ID " .. tostring(reputation.factionID or "unknown") }
            addValue(parts, "standing", reactionText(reputation.reaction))
            if reputation.currentStanding ~= nil and reputation.currentReactionThreshold ~= nil and reputation.nextReactionThreshold ~= nil then
                addValue(parts, "standing progress", ns.FormatCount(reputation.currentStanding - reputation.currentReactionThreshold)
                    .. "/" .. ns.FormatCount(reputation.nextReactionThreshold - reputation.currentReactionThreshold))
            end
            addValue(parts, "major faction", boolText(reputation.isMajorFaction))
            addValue(parts, "watched", boolText(reputation.isWatched))
            append(lines, "- " .. plain(reputation.name or "Unknown faction") .. " (" .. table.concat(parts, "; ") .. ")")
        end
    elseif category == "decorInventory" then
        local decor = snapshot.decorInventory or {}
        if decor.totalOwnedCount ~= nil then append(lines, "- Total owned copies: " .. ns.FormatCount(decor.totalOwnedCount)) end
        if decor.maxOwnedCount ~= nil then append(lines, "- Collection capacity: " .. ns.FormatCount(decor.maxOwnedCount)) end
        if decor.truncated then append(lines, "- **Truncated:** yes") end
        for _, row in ipairs(decor.packedItems or {}) do
            local flags = tonumber(row[9]) or 0
            local properties = {}
            if flags % 2 >= 1 then properties[#properties + 1] = "unique trophy" end
            if flags % 4 >= 2 then properties[#properties + 1] = "indoors" end
            if flags % 8 >= 4 then properties[#properties + 1] = "outdoors" end
            append(lines, "- " .. plain(row[2] or "Unknown decor")
                .. " (record ID " .. tostring(row[1] or "unknown")
                .. (tonumber(row[3]) and row[3] > 0 and "; item ID " .. tostring(row[3]) or "")
                .. "): stored " .. ns.FormatCount(row[5] or 0)
                .. ", placed " .. ns.FormatCount(row[6] or 0)
                .. ", redeemable " .. ns.FormatCount(row[7] or 0)
                .. ", destroyable " .. ns.FormatCount(row[8] or 0)
                .. (#properties > 0 and "; " .. table.concat(properties, ", ") or ""))
        end
        for _, item in ipairs(decor.items or {}) do
            append(lines, "- " .. plain(item.name or "Unknown decor")
                .. " (record ID " .. tostring(item.recordID or "unknown")
                .. (item.itemID and "; item ID " .. tostring(item.itemID) or "") .. ")")
        end
    elseif category == "questLog" then
        local quests = snapshot.questLog or {}
        if quests.truncated then append(lines, "- **Truncated:** yes") end
        for _, quest in ipairs(quests.entries or {}) do
            local parts = { "quest ID " .. tostring(quest.questID or "unknown") }
            addValue(parts, "level", quest.level)
            addValue(parts, "tag", quest.tag and quest.tag.name)
            addValue(parts, "complete", boolText(quest.isComplete))
            addValue(parts, "failed", boolText(quest.isFailed))
            addValue(parts, "suggested group", quest.suggestedGroup and quest.suggestedGroup > 0 and quest.suggestedGroup or nil, true)
            append(lines, "- " .. plain(quest.title or "Unknown quest") .. " (" .. table.concat(parts, "; ") .. ")")
            for _, objective in ipairs(quest.objectives or {}) do
                append(lines, "  - " .. plain(objective.text or "Objective progress")
                    .. (objective.finished ~= nil and "; complete " .. boolText(objective.finished) or ""))
            end
            if quest.waypoint then
                append(lines, "  - Waypoint: map " .. tostring(quest.waypoint.mapID)
                    .. ", " .. tostring(quest.waypoint.x) .. ", " .. tostring(quest.waypoint.y))
            end
            if quest.timer then
                append(lines, "  - Timer: " .. ns.FormatCount(quest.timer.elapsedSeconds or 0)
                    .. "/" .. ns.FormatCount(quest.timer.totalSeconds or 0) .. " seconds")
            end
        end
    elseif category == "professionRecipes" then
        local professions = snapshot.professionRecipes or {}
        append(lines, "_Cached positive observations from Retail's profession list, including recipes, gathering techniques and bonuses. Missing entries remain unknown; reopen a profession after learning something new. Skill levels are read separately and have their own time._")
        append(lines, "")
        if professions.reason then append(lines, plain(professions.reason)) append(lines, "") end
        if professions.truncated then append(lines, "**Truncated:** yes") append(lines, "") end
        for _, profession in ipairs(professions.professions or {}) do
            local skill = profession.skillLevel and (" — skill " .. ns.FormatCount(profession.skillLevel)
                .. (profession.maxSkillLevel and "/" .. ns.FormatCount(profession.maxSkillLevel) or "")) or ""
            append(lines, "### " .. plain(profession.name or "Unknown profession") .. skill)
            append(lines, "")
            append(lines, "Skill line ID: " .. tostring(profession.skillLineID or "unknown"))
            if profession.skillCapturedAt then append(lines, "Skill level read: " .. capturedTime(profession.skillCapturedAt)) end
            if profession.capturedAt then append(lines, "Recipes last seen: " .. capturedTime(profession.capturedAt)) end
            if #(profession.recipes or {}) == 0 then append(lines, "Recipes: unknown until this profession is opened") end
            append(lines, "")
            for _, recipe in ipairs(profession.recipes or {}) do
                append(lines, "- " .. plain(recipe.name or "Unknown recipe")
                    .. " (recipe ID " .. tostring(recipe.recipeID or "unknown") .. ")")
            end
            append(lines, "")
        end
    end

    if categoryCount(snapshot, category) == 0 and #lines == 2 then append(lines, "_No records captured._") end
    return table.concat(lines, "\n")
end

function ns.GetExportCategoryInfo(snapshot, category, includeCharacters)
    local options = snapshot.exportOptions or {}
    local enabled = options[category] ~= false
    if category == "questHistory" or category == "achievements" then enabled = options[category] == true end
    local unavailable = enabled and categoryUnavailable(snapshot, category)
    local count = categoryCount(snapshot, category)
    local section = enabled and includeCharacters ~= false and reportSection(snapshot, category) or ""
    return {
        enabled = enabled,
        count = count,
        unavailable = unavailable,
        truncated = enabled and snapshot[CATEGORY_FIELDS[category]]
            and snapshot[CATEGORY_FIELDS[category]].truncated == true or false,
        characters = #section,
        title = CATEGORY_TITLES[category],
    }
end

function ns.BuildAIReport(snapshot, checkpoint)
    snapshot = snapshot or ns.BuildSnapshot()
    local characterData = snapshot.character or {}
    local characterLabel = plain(characterData.name or "Unknown") .. "-" .. plain(characterData.realm or "Unknown realm")
    local lines = { "# HammerLink character report — " .. characterLabel, "" }
    append(lines, "> Captured from World of Warcraft by HammerLink. Omitted, unavailable and unknown data are not evidence that a character has none.")
    append(lines, "")
    append(lines, "- Captured at: " .. capturedTime(snapshot.capturedAt))
    append(lines, "- HammerLink format version: " .. tostring(snapshot.format or "unknown"))
    append(lines, "- Character: " .. characterLabel)
    append(lines, "- Class: " .. classText(characterData.class))
    append(lines, "- Level: " .. tostring(characterData.level or "unknown"))
    append(lines, "- Specialisation: " .. specialisationText(characterData.specID))
    if characterData.equippedItemLevel ~= nil then
        append(lines, "- Equipped item level: " .. decimalText(characterData.equippedItemLevel))
    end
    if characterData.overallItemLevel ~= nil then
        append(lines, "- Overall item level: " .. decimalText(characterData.overallItemLevel))
    end
    append(lines, "")
    append(lines, "## Export scope")
    append(lines, "")
    for _, category in ipairs(CATEGORY_ORDER) do
        if ns.IsExportSupported(category) then
            if checkpoint then checkpoint() end
            local info = ns.GetExportCategoryInfo(snapshot, category, false)
            local state
            if not info.enabled then state = "omitted by export settings"
            elseif info.unavailable then state = "unavailable or unknown"
            else state = "included — " .. recordCountText(info.count) end
            if info.truncated then state = state .. "; truncated" end
            append(lines, "- " .. info.title .. ": " .. state)
        end
    end
    for _, category in ipairs(CATEGORY_ORDER) do
        if ns.IsExportSupported(category) and ns.GetExportCategoryInfo(snapshot, category, false).enabled then
            if checkpoint then checkpoint(true) end
            append(lines, "")
            append(lines, reportSection(snapshot, category))
        end
    end
    append(lines, "")
    append(lines, "---")
    append(lines, "Generated by HammerLink " .. tostring(snapshot.addonVersion or ns.VERSION or "unknown") .. ". The addon did not upload this report.")
    return table.concat(lines, "\n")
end

function ns.BuildExport(snapshot, checkpoint)
    snapshot = snapshot or ns.BuildSnapshot()
    -- Trim this generated export without changing the chooser's capture.
    if snapshot.achievements then
        local copy = {}
        for key, value in pairs(snapshot) do copy[key] = value end
        snapshot = copy
        local source = snapshot.achievements
        local achievementCopy = {}
        for key, value in pairs(source) do achievementCopy[key] = value end
        achievementCopy.entries, achievementCopy.summary, achievementCopy.truncationReasons = {}, {}, {}
        for index, entry in ipairs(source.entries) do achievementCopy.entries[index] = entry end
        for key, value in pairs(source.summary) do achievementCopy.summary[key] = value end
        for key, value in pairs(source.truncationReasons) do achievementCopy.truncationReasons[key] = value end
        snapshot.achievements = achievementCopy
    end
    if checkpoint then checkpoint("serializing") end
    local json = encode(snapshot, checkpoint)
    local function omitQuestTitles()
        local history = snapshot.questHistory
        if not history or history.titlePolicy == "ids_and_status_only_for_size"
            or (history.summary.titlesExported or 0) == 0 then return false end
        local copy = {}
        for key, value in pairs(snapshot) do copy[key] = value end
        snapshot = copy
        snapshot.questHistory = ns.QuestHistoryWithoutTitles(history, checkpoint)
        json = encode(snapshot, checkpoint)
        return true
    end
    local trimmed = 0
    local achievements = snapshot.achievements
    -- The importer bounds both decompressed bytes and encoded length. Remove
    -- whole records, retaining coverage metadata and explicit incomplete states.
    local function trimAchievements()
        if not achievements or #achievements.entries == 0 then return false end
        local count = math.max(1, math.ceil(#achievements.entries / 10))
        for _ = 1, count do table.remove(achievements.entries) trimmed = trimmed + 1 end
        achievements.truncated = true
        achievements.truncationReasons.payload_size_limit = true
        achievements.summary.omittedForPayloadSize = trimmed
        ns.SummarizeAchievements(achievements)
        if checkpoint then checkpoint("serializing") end
        json = encode(snapshot, checkpoint)
        return true
    end
    while #json > MAX_DECOMPRESSED_BYTES do
        assert(omitQuestTitles() or trimAchievements(), "Selected data exceeds the export size limit. Choose fewer categories.")
    end
    if checkpoint then checkpoint("compressing", 0, #json) end
    local compressed = LibDeflate:CompressDeflate(json, { level = 3, checkpoint = checkpoint })
    assert(compressed, "could not compress export")
    if checkpoint then checkpoint("encoding", 0, #compressed) end
    local printable = LibDeflate:EncodeForPrint(compressed, checkpoint)
    while #printable > MAX_ENCODED_LENGTH do
        assert(omitQuestTitles() or trimAchievements(), "Selected data exceeds the export size limit. Choose fewer categories.")
        if checkpoint then checkpoint("compressing", 0, #json) end
        compressed = LibDeflate:CompressDeflate(json, { level = 3, checkpoint = checkpoint })
        assert(compressed, "could not compress export")
        if checkpoint then checkpoint("encoding", 0, #compressed) end
        printable = LibDeflate:EncodeForPrint(compressed, checkpoint)
    end
    return ns.PREFIX .. printable, #json, snapshot
end

local function clock() return debugprofilestop and debugprofilestop() or GetTime() * 1000 end

-- Collects an automated export's snapshot, and its report if wanted, a few
-- milliseconds a frame. Calls back with (snapshot, report), or with
-- (nil, nil, reason), where reason is "combat", "collect" or "report".
function ns.CollectSnapshotAsync(options, withReport, callback)
    local cancelled, started, phase = false, 0, "collect"
    local function checkpoint(nextFrame, delay)
        if nextFrame or clock() - started >= BACKGROUND_BUDGET then coroutine.yield(delay) end
    end
    local task = coroutine.create(function()
        local snapshot = ns.BuildSnapshot(options, false, checkpoint)
        phase = "report"
        return snapshot, withReport and ns.BuildAIReport(snapshot, checkpoint) or nil
    end)
    local function step()
        if cancelled then return end
        -- Values can be secret in combat, so half a snapshot is thrown away.
        if InCombatLockdown() then callback(nil, nil, "combat") return end
        started = clock()
        local ok, snapshot, report = coroutine.resume(task)
        if not ok then
            callback(nil, nil, phase)
        elseif coroutine.status(task) == "dead" then
            callback(snapshot, report)
        else
            -- Until it's done, the first value is how long to wait.
            C_Timer.After(snapshot or 0, step)
        end
    end
    C_Timer.After(0, step)
    return function() cancelled = true end
end

-- coroutine.resume catches errors without putting yields across a Lua 5.1
-- pcall boundary. Each resume gets its own time budget and a later frame.
-- background is for automated exports: a smaller budget, and it waits for
-- combat to end.
function ns.BuildExportAsync(snapshot, callback, progress, background)
    local cancelled = false
    local budget = background and BACKGROUND_BUDGET or 4
    local started, checks = 0, 0
    local phase, position, total = "serializing", 0, nil
    local function checkpoint(newPhase, newPosition, newTotal)
        if newPhase then
            if phase ~= newPhase then position, total = 0, nil end
            phase = newPhase
            position = newPosition or position
            total = newTotal or total
        end
        checks = checks + 1
        if checks % 32 == 0 and (clock() - started >= budget or checks >= 16384) then coroutine.yield() end
    end
    local task = coroutine.create(function()
        local captured = snapshot
        snapshot = nil
        return ns.BuildExport(captured, checkpoint)
    end)
    local function step()
        if cancelled then return end
        if background and InCombatLockdown() then C_Timer.After(1, step) return end
        started = clock()
        checks = 0
        local ok, code, bytes, exported = coroutine.resume(task)
        if not ok or coroutine.status(task) == "dead" then
            task = nil
            local done = callback
            callback, progress = nil, nil
            if ok then done(code, bytes, exported) else done(nil, nil, nil, tostring(code)) end
        else
            if progress then progress(phase, position, total) end
            C_Timer.After(0, step)
        end
    end
    C_Timer.After(0, step)
    return function()
        cancelled = true
        task, snapshot, callback, progress = nil, nil, nil, nil
    end
end
