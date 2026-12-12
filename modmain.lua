local IsPaused = GLOBAL.IsPaused
local pcall = GLOBAL.pcall
local error = GLOBAL.error
local NearbyCrafting = GLOBAL.require("nearby_crafting")

-- 读取并注入 Mod 配置项
local SEARCH_RADIUS = GetModConfigData("search_radius")
if type(SEARCH_RADIUS) ~= "number" or SEARCH_RADIUS <= 0 then
    SEARCH_RADIUS = 12
end

local function ReadPriority(name, default_val)
    local v = GetModConfigData(name)
    if type(v) == "number" and v >= 1 and v <= 4 then
        return v
    end
    return default_val
end

local PRIORITY_GROUND = ReadPriority("priority_ground", 1)
local PRIORITY_CHEST = ReadPriority("priority_chest", 2)
local PRIORITY_PET = ReadPriority("priority_pet", 3)
local PRIORITY_PLAYER = ReadPriority("priority_player", 4)
local CONTAINER_SCOPE = GetModConfigData("container_scope") or "all"

local INCLUDE_GROUND = GetModConfigData("include_ground")
if INCLUDE_GROUND == nil then
    INCLUDE_GROUND = true
end

local EXTEND_TECH_RANGE = GetModConfigData("extend_tech_range")
if EXTEND_TECH_RANGE == nil then
    EXTEND_TECH_RANGE = true
end

NearbyCrafting.Configure({
    search_radius = SEARCH_RADIUS,
    priority_ground = PRIORITY_GROUND,
    priority_chest = PRIORITY_CHEST,
    priority_pet = PRIORITY_PET,
    priority_player = PRIORITY_PLAYER,
    container_scope = CONTAINER_SCOPE,
    include_ground = INCLUDE_GROUND,
    extend_tech_range = EXTEND_TECH_RANGE,
})

-- ============================================================================
-- Hook 1：Inventory 组件（严格仅在制作作用域内生效，零非制作副作用）
-- 采用类原型一次性包装，兼容本体 / 巨人国 / 海难 / 哈姆雷特全部 4 个版本
-- ============================================================================
local inventory_patched = false
AddComponentPostInit("inventory", function(self)
    if inventory_patched then
        return
    end
    local mt = GLOBAL.getmetatable(self)
    if mt == nil then
        return
    end
    inventory_patched = true

    local old_count = mt.Count
    local old_get_crafting_ingredient = mt.GetCraftingIngredient
    local old_remove_item = mt.RemoveItem
    local old_consume_by_name = mt.ConsumeByName

    if old_count ~= nil then
        mt.Count = function(inv, item, checkallcontainers)
            local total = old_count(inv, item, checkallcontainers)
            if checkallcontainers and NearbyCrafting.IsInScope(inv.inst) then
                total = total + NearbyCrafting.CountNearby(inv.inst, item)
            end
            return total
        end
    end

    if old_get_crafting_ingredient ~= nil then
        mt.GetCraftingIngredient = function(inv, item, amount)
            if NearbyCrafting.IsInScope(inv.inst) then
                return NearbyCrafting.GetCraftingIngredient(inv, old_get_crafting_ingredient, item, amount)
            end
            return old_get_crafting_ingredient(inv, item, amount)
        end
    end

    if old_remove_item ~= nil then
        mt.RemoveItem = function(inv, item, wholestack, checkallcontainers)
            if checkallcontainers and NearbyCrafting.IsInScope(inv.inst) then
                return NearbyCrafting.RemoveItemForCrafting(inv, old_remove_item, item, wholestack, checkallcontainers)
            end
            return old_remove_item(inv, item, wholestack, checkallcontainers)
        end
    end

    if old_consume_by_name ~= nil and old_count ~= nil then
        mt.ConsumeByName = function(inv, item, amount, checkallcontainers)
            if checkallcontainers and NearbyCrafting.IsInScope(inv.inst) then
                return NearbyCrafting.ConsumeByNameForCrafting(
                    inv,
                    old_count,
                    old_consume_by_name,
                    item,
                    amount,
                    checkallcontainers
                )
            end
            return old_consume_by_name(inv, item, amount, checkallcontainers)
        end
    end
end)

-- ============================================================================
-- Hook 2：Builder 组件（为 CanBuild / GetIngredients / RemoveIngredients 开启制作作用域）
-- 完整保留原版潮湿度、预打包建筑、智慧帽、角色血/理智配方、哈姆雷特呼噜币找零等全部逻辑
-- ============================================================================
local builder_patched = false
AddComponentPostInit("builder", function(self)
    if builder_patched then
        return
    end
    local mt = GLOBAL.getmetatable(self)
    if mt == nil then
        return
    end
    builder_patched = true

    local old_can_build = mt.CanBuild
    local old_get_ingredients = mt.GetIngredients
    local old_remove_ingredients = mt.RemoveIngredients
    local old_evaluate_tech_trees = mt.EvaluateTechTrees

    if old_can_build ~= nil then
        mt.CanBuild = function(builder, recname)
            return NearbyCrafting.WithScope(builder.inst, old_can_build, builder, recname)
        end
    end

    if old_get_ingredients ~= nil then
        mt.GetIngredients = function(builder, recname)
            -- 实际准备扣除材料时强制使用最新实时状态，防止同帧前序消耗残留缓存
            NearbyCrafting.InvalidateCache(builder.inst)
            return NearbyCrafting.WithScope(builder.inst, old_get_ingredients, builder, recname)
        end
    end

    if old_remove_ingredients ~= nil then
        mt.RemoveIngredients = function(builder, ingredients, recname)
            local ok, res = pcall(function()
                return NearbyCrafting.WithScope(builder.inst, old_remove_ingredients, builder, ingredients, recname)
            end)
            NearbyCrafting.InvalidateCache(builder.inst)
            -- 扣除完成后立即同步刷新制作栏（避免连造时显示延迟）
            if builder.inst ~= nil and builder.inst:IsValid() then
                NearbyCrafting.CheckAndRefreshUI(builder.inst, true)
            end
            if not ok then
                error(res, 0)
            end
            return res
        end
    end

    if old_evaluate_tech_trees ~= nil then
        mt.EvaluateTechTrees = function(builder)
            return NearbyCrafting.EvaluateTechTrees(builder, old_evaluate_tech_trees)
        end
    end
end)

-- ============================================================================
-- Hook 3：RecipePopup（让配方详情面板准确显示“身上 + 附近箱子 + 附近地面”总材料数）
-- ============================================================================
AddClassPostConstruct("widgets/recipepopup", function(self)
    local old_refresh = self.Refresh
    if old_refresh == nil then
        return
    end
    self.Refresh = function(popup)
        if popup.owner ~= nil then
            return NearbyCrafting.WithScope(popup.owner, old_refresh, popup)
        end
        return old_refresh(popup)
    end
end)

-- ============================================================================
-- Hook 4：CraftTabs（在批量刷新全配方栏的外层包裹单帧作用域，复用一次扫描快照）
-- ============================================================================
AddClassPostConstruct("widgets/crafttabs", function(self)
    local old_do_update = self.DoUpdateRecipes
    if old_do_update == nil then
        return
    end
    self.DoUpdateRecipes = function(tabs)
        if tabs.needtoupdate and tabs.owner ~= nil then
            return NearbyCrafting.WithScope(tabs.owner, old_do_update, tabs)
        end
        return old_do_update(tabs)
    end
end)

-- ============================================================================
-- Hook 5：PlayerPostInit（低开销定时检测附近容器/地面材料变化，动态亮起/刷新制作栏）
-- ============================================================================
local POLL_INTERVAL = 0.25

AddPlayerPostInit(function(player)
    if player == nil then
        return
    end

    player._nearby_crafting_sig = nil

    -- 延迟一帧做初次签名并刷新，确保开局站在箱子旁立即亮起
    player:DoTaskInTime(0.1, function(inst)
        if inst:IsValid() then
            NearbyCrafting.CheckAndRefreshUI(inst, false)
        end
    end)

    player._nearby_crafting_task = player:DoPeriodicTask(POLL_INTERVAL, function(inst)
        if not inst:IsValid() then
            return
        end
        if IsPaused and IsPaused() then
            return
        end
        if inst.components and inst.components.health and inst.components.health:IsDead() then
            return
        end
        NearbyCrafting.CheckAndRefreshUI(inst, false)
    end)
end)
