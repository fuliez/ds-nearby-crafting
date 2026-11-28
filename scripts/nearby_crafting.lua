-- ============================================================================
-- 附近取材制作（Nearby Crafting）核心引擎
-- 适用于《饥荒：单机版》（本体 / 巨人国 / 海难 / 哈姆雷特，API Version 6）
--
-- 设计原则：
--   1. 作用域隔离：仅在制作系统（Builder / RecipePopup / CraftTabs）作用域内生效，
--      绝不干扰商店购物、任务交付或其他非制作逻辑。
--   2. 单帧快照缓存：一帧内多次检查数百个配方只执行一次 TheSim:FindEntities，
--      并预构建 prefab -> count 哈希表，零卡顿。
--   3. 全 DLC 安全边界：自动排除烹饪锅、熔炉、打包纸、货架展柜、传送台基座、
--      燃烧/烧毁容器、未触发陷阱箱、已布置陷阱/地雷、商店商品及跨房间实体；
--      原生支持哈姆雷特共享根箱（roottrunk_child）去重读取。
-- ============================================================================

local NearbyCrafting = {}

-- 绝对排除的特殊容器 Prefab
local EXCLUDED_CONTAINER_PREFABS = {
    teleportato_base = true,
    teleportato_sw_base = true,
    teleportato_hamlet_base = true,
    roottrunk = true, -- 根箱隐藏实体不直接空间检索，由附近的 roottrunk_child 映射
}

-- FindEntities 排除标签（同时隔离单机 INLIMBO 与哈姆雷特跨房间 INTERIOR_LIMBO）
local SEARCH_EXCLUDE_TAGS = { "INLIMBO", "INTERIOR_LIMBO", "FX", "NOCLICK", "DECOR", "player" }

-- 默认配置（会由 modmain 注入实际 GetModConfigData 值）
local DEFAULT_CONFIG = {
    search_radius = 12,
    consume_priority = "player_first",
    container_scope = "all",
    include_ground = true,
}

local active_config = {
    search_radius = DEFAULT_CONFIG.search_radius,
    consume_priority = DEFAULT_CONFIG.consume_priority,
    container_scope = DEFAULT_CONFIG.container_scope,
    include_ground = DEFAULT_CONFIG.include_ground,
}

-- 按玩家实体记录制作作用域深度（支持嵌套调用 + pcall 异常安全退出）
local scope_depth_by_inst = setmetatable({}, { __mode = "k" })

-- 按玩家实体记录单帧扫描快照缓存
local scan_cache_by_inst = setmetatable({}, { __mode = "k" })

function NearbyCrafting.Configure(cfg)
    if type(cfg) ~= "table" then
        return
    end
    if type(cfg.search_radius) == "number" and cfg.search_radius > 0 then
        active_config.search_radius = cfg.search_radius
    end
    if cfg.consume_priority == "player_first"
        or cfg.consume_priority == "ground_first"
        or cfg.consume_priority == "chest_first"
    then
        active_config.consume_priority = cfg.consume_priority
    end
    if cfg.container_scope == "all"
        or cfg.container_scope == "chest_and_pet"
        or cfg.container_scope == "chest_only"
        or cfg.container_scope == "none"
    then
        active_config.container_scope = cfg.container_scope
    end
    if cfg.include_ground ~= nil then
        active_config.include_ground = cfg.include_ground and true or false
    end
end

function NearbyCrafting.GetConfig()
    return active_config
end

function NearbyCrafting.EnterScope(inst)
    if inst == nil then
        return
    end
    scope_depth_by_inst[inst] = (scope_depth_by_inst[inst] or 0) + 1
end

function NearbyCrafting.ExitScope(inst)
    if inst == nil then
        return
    end
    local depth = (scope_depth_by_inst[inst] or 0) - 1
    if depth <= 0 then
        scope_depth_by_inst[inst] = nil
    else
        scope_depth_by_inst[inst] = depth
    end
end

function NearbyCrafting.IsInScope(inst)
    return inst ~= nil and (scope_depth_by_inst[inst] or 0) > 0
end

function NearbyCrafting.InvalidateCache(inst)
    if inst ~= nil then
        scan_cache_by_inst[inst] = nil
    end
end

-- 在制作作用域内安全执行函数（异常时确保退出作用域，绝不卡死状态）
function NearbyCrafting.WithScope(inst, fn, ...)
    if inst == nil then
        return fn(...)
    end
    NearbyCrafting.EnterScope(inst)
    local results = { pcall(fn, ...) }
    NearbyCrafting.ExitScope(inst)
    if not results[1] then
        error(results[2], 0)
    end
    return unpack(results, 2)
end

-- 获取物品堆叠数
local function GetStackSize(item)
    if item == nil or not item:IsValid() then
        return 0
    end
    if item.components and item.components.stackable then
        return item.components.stackable:StackSize() or 1
    end
    return 1
end

-- 计算二维水平距离平方（避免开方）
local function DistSqXZ(ax, az, bx, bz)
    local dx = ax - bx
    local dz = az - bz
    return dx * dx + dz * dz
end

-- 判断一个实体是否为合法的“附近储物容器”（不包含已打开容器和玩家穿戴背包，防止重复计算）
local function IsEligibleNearbyContainer(ent, player, inv, container_scope)
    if container_scope == "none" then
        return false
    end
    if ent == nil or ent == player or not ent:IsValid() then
        return false
    end
    local cmp = ent.components
    if cmp == nil or cmp.container == nil then
        return false
    end
    local container = cmp.container

    -- 排除玩家身上背着的背包与当前已打开的容器（原版 Inventory 已计入）
    if inv ~= nil then
        if ent == inv.overflow then
            return false
        end
        if inv.opencontainers ~= nil and inv.opencontainers[ent] then
            return false
        end
    end

    -- 排除被任何实体持有的容器（例如背包里嵌套的背包、生物背着的容器）
    if cmp.inventoryitem ~= nil and cmp.inventoryitem.owner ~= nil then
        return false
    end

    -- 排除基础非法标签/状态
    if ent:HasTag("INLIMBO") or ent:HasTag("INTERIOR_LIMBO") or ent:HasTag("burnt") or ent:HasTag("bundle") then
        return false
    end
    if cmp.burnable ~= nil and cmp.burnable:IsBurning() then
        return false
    end
    if cmp.lock ~= nil and cmp.lock:IsLocked() then
        return false
    end
    -- 排除带有未触发陷阱/彩蛋脚本的箱子（避免绕过原版陷阱事件）
    if cmp.scenariorunner ~= nil then
        return false
    end

    -- 排除特殊功能容器：烹饪锅、便携锅、熔炉、打包纸、货架、传送台
    if container.excludefromcrafting then
        return false
    end
    if container.isshelf then
        return false
    end
    if container.type == "cooker" then
        return false
    end
    if cmp.stewer ~= nil or cmp.melter ~= nil then
        return false
    end

    local prefab = ent.prefab or ""
    if EXCLUDED_CONTAINER_PREFABS[prefab] then
        return false
    end
    if string.sub(prefab, 1, 6) == "shelf_" or prefab == "shelf" then
        return false
    end

    -- 船舱（type == "boat"）原版 canbeopened 默认为 false，需特殊放行；其余不可打开容器全部排除
    local is_boat = (container.type == "boat")
    if not container.canbeopened and not is_boat then
        return false
    end

    -- 槽位校验
    local numslots = container.GetNumSlots and container:GetNumSlots() or container.numslots or 0
    if numslots <= 0 then
        return false
    end

    -- 按配置过滤容器类型范围
    local is_pack = (container.type == "pack")
    local is_pet = ent:HasTag("companion") or ent:HasTag("chester") or ent:HasTag("packim") or ent:HasTag("ro_bin")

    if container_scope == "chest_only" then
        if is_boat or is_pack or is_pet then
            return false
        end
    elseif container_scope == "chest_and_pet" then
        if is_boat or is_pack then
            return false
        end
    end

    return true
end

-- 判断一个实体是否为合法的“附近地面物品”
local function IsEligibleGroundItem(ent, player)
    if ent == nil or ent == player or not ent:IsValid() then
        return false
    end
    local cmp = ent.components
    if cmp == nil or cmp.inventoryitem == nil then
        return false
    end
    local invitem = cmp.inventoryitem

    -- 必须无归属（真正在地面上，不在任何容器/角色背包内）
    if invitem.owner ~= nil then
        return false
    end
    -- 必须是可正常拾取的物品（天然排除地面活蹦乱跳的兔子/鸟/蜜蜂/章鱼箱等 canbepickedup=false 实体）
    if not invitem.canbepickedup then
        return false
    end

    -- 排除不可见/跨房间/沉底/下落中/特效/不可点击物体
    if ent:HasTag("INLIMBO")
        or ent:HasTag("INTERIOR_LIMBO")
        or ent:HasTag("sunken")
        or ent:HasTag("falling")
        or ent:HasTag("FX")
        or ent:HasTag("NOCLICK")
    then
        return false
    end

    -- 排除燃烧中且不可燃拾的物品
    if cmp.burnable ~= nil and cmp.burnable:IsBurning() and not invitem.canbepickedupwhileburning then
        return false
    end

    -- 哈姆雷特商店与货架商品严格保护（杜绝商店内直接白嫖合成）
    if ent.onshelf ~= nil
        or ent.bookshelf ~= nil
        or ent:HasTag("bookshelfed")
        or cmp.shopped ~= nil
        or cmp.shopdispenser ~= nil
        or ent:HasTag("cost_one_oinc")
    then
        return false
    end

    -- 排除已布置或已触发的陷阱/地雷（防止拆掉基地防御陷阱）
    if cmp.trap ~= nil and (cmp.trap.isset or cmp.trap.issprung) then
        return false
    end
    if cmp.mine ~= nil and not cmp.mine.inactive then
        return false
    end

    -- 排除装有物品的容器本体（防止把装满东西的地上背包本身当材料销毁）
    if cmp.container ~= nil and cmp.container.IsEmpty and not cmp.container:IsEmpty() then
        return false
    end

    return true
end

-- 检查玩家当前是否已经打开了任意一个哈姆雷特根箱（若已打开，则原版 opencontainers 已包含全部根箱物品）
local function HasOpenRootTrunk(inv)
    if inv == nil or inv.opencontainers == nil then
        return false
    end
    for container_inst in pairs(inv.opencontainers) do
        if container_inst ~= nil and container_inst:IsValid() and container_inst.prefab == "roottrunk_child" then
            return true
        end
    end
    return false
end

-- 获取哈姆雷特共享根箱底层容器（若存在）
local function GetSharedRootTrunkEntity()
    local world = GetWorld and GetWorld() or nil
    if world ~= nil and world.components ~= nil and world.components.roottrunkinventory ~= nil then
        local trunk = world.components.roottrunkinventory.trunk
        if trunk ~= nil and trunk:IsValid() and trunk.components ~= nil and trunk.components.container ~= nil then
            return trunk
        end
    end
    return nil
end

-- 扫描玩家周围的合法容器与地面物品，并构建单帧缓存快照
function NearbyCrafting.GetNearbySnapshot(player, force_refresh)
    if player == nil or not player:IsValid() or player.Transform == nil then
        return { containers = {}, ground_items = {}, counts = {} }
    end

    local now = GetTime and GetTime() or 0
    local cached = scan_cache_by_inst[player]
    if not force_refresh and cached ~= nil and cached.time == now then
        return cached
    end

    local radius = active_config.search_radius or DEFAULT_CONFIG.search_radius
    local container_scope = active_config.container_scope or DEFAULT_CONFIG.container_scope
    local include_ground = active_config.include_ground ~= false

    local containers = {}
    local ground_items = {}
    local counts = {}

    if (container_scope ~= "none" or include_ground) and radius > 0 then
        local px, py, pz = player.Transform:GetWorldPosition()
        local ents = TheSim:FindEntities(px, py, pz, radius, nil, SEARCH_EXCLUDE_TAGS)
        local inv = player.components and player.components.inventory or nil

        local seen_container = {}
        local roottrunk_added = false
        local roottrunk_open = HasOpenRootTrunk(inv)

        for _, ent in ipairs(ents) do
            if ent ~= nil and ent ~= player and ent:IsValid() and ent.Transform ~= nil then
                local ex, _, ez = ent.Transform:GetWorldPosition()
                local dsq = DistSqXZ(px, pz, ex, ez)

                -- 1. 收集附近合法容器
                if container_scope ~= "none" and IsEligibleNearbyContainer(ent, player, inv, container_scope) then
                    if ent.prefab == "roottrunk_child" then
                        -- 哈姆雷特共享根箱：未打开时物品存于世界共享 roottrunk 中，去重仅计入一次
                        if not roottrunk_open and not roottrunk_added then
                            local shared_trunk = GetSharedRootTrunkEntity()
                            if shared_trunk ~= nil and not seen_container[shared_trunk] then
                                seen_container[shared_trunk] = true
                                roottrunk_added = true
                                table.insert(containers, {
                                    ent = shared_trunk,
                                    container = shared_trunk.components.container,
                                    dsq = dsq,
                                })
                            end
                        end
                    elseif not seen_container[ent] then
                        seen_container[ent] = true
                        table.insert(containers, {
                            ent = ent,
                            container = ent.components.container,
                            dsq = dsq,
                        })
                    end
                end

                -- 2. 收集附近合法地面物品
                if include_ground and IsEligibleGroundItem(ent, player) then
                    local sz = GetStackSize(ent)
                    if sz > 0 and ent.prefab ~= nil then
                        table.insert(ground_items, {
                            item = ent,
                            prefab = ent.prefab,
                            stacksize = sz,
                            dsq = dsq,
                        })
                        counts[ent.prefab] = (counts[ent.prefab] or 0) + sz
                    end
                end
            end
        end

        -- 附近容器按距离由近到远排序，并汇总容器内各材料数量
        if #containers > 1 then
            table.sort(containers, function(a, b)
                if a.dsq ~= b.dsq then
                    return a.dsq < b.dsq
                end
                return (a.ent.GUID or 0) < (b.ent.GUID or 0)
            end)
        end

        for _, entry in ipairs(containers) do
            local slots = entry.container.slots
            if slots ~= nil then
                for _, item in pairs(slots) do
                    if item ~= nil and item:IsValid() and item.prefab ~= nil then
                        local sz = GetStackSize(item)
                        if sz > 0 then
                            counts[item.prefab] = (counts[item.prefab] or 0) + sz
                        end
                    end
                end
            end
        end

        -- 附近地面物品排序：小堆叠优先（清理零散物品），同堆叠数则距离由近到远
        if #ground_items > 1 then
            table.sort(ground_items, function(a, b)
                if a.stacksize ~= b.stacksize then
                    return a.stacksize < b.stacksize
                end
                if a.dsq ~= b.dsq then
                    return a.dsq < b.dsq
                end
                return (a.item.GUID or 0) < (b.item.GUID or 0)
            end)
        end
    end

    local snapshot = {
        time = now,
        containers = containers,
        ground_items = ground_items,
        counts = counts,
    }
    scan_cache_by_inst[player] = snapshot
    return snapshot
end

-- 统计玩家周围（不含自身背包与已打开容器）某种材料的总数量
function NearbyCrafting.CountNearby(player, prefab)
    if player == nil or prefab == nil then
        return 0
    end
    local snapshot = NearbyCrafting.GetNearbySnapshot(player, false)
    return snapshot.counts[prefab] or 0
end

-- 从附近容器收集指定数量的制作材料（放入 crafting_items 表，返回新增数量）
local function CollectFromNearbyContainers(snapshot, prefab, needed, crafting_items)
    if needed <= 0 then
        return 0
    end
    local collected = 0
    for _, entry in ipairs(snapshot.containers) do
        local container = entry.container
        if entry.ent:IsValid() and container ~= nil then
            local items = container:GetCraftingIngredient(prefab, needed - collected, true)
            for item_inst, cnt in pairs(items) do
                if item_inst ~= nil and item_inst:IsValid() and cnt > 0 then
                    crafting_items[item_inst] = (crafting_items[item_inst] or 0) + cnt
                    collected = collected + cnt
                end
            end
            if collected >= needed then
                break
            end
        end
    end
    return collected
end

-- 从附近地面物品收集指定数量的制作材料（放入 crafting_items 表，返回新增数量）
local function CollectFromGroundItems(snapshot, prefab, needed, crafting_items)
    if needed <= 0 then
        return 0
    end
    local collected = 0
    for _, entry in ipairs(snapshot.ground_items) do
        if entry.prefab == prefab and entry.item ~= nil and entry.item:IsValid() then
            local already = crafting_items[entry.item] or 0
            local avail = GetStackSize(entry.item) - already
            if avail > 0 then
                local take = math.min(avail, needed - collected)
                crafting_items[entry.item] = already + take
                collected = collected + take
                if collected >= needed then
                    break
                end
            end
        end
    end
    return collected
end

-- 从玩家自身（含已打开容器、主物品栏、穿戴背包、鼠标手持）收集指定数量材料
local function CollectFromPlayer(inv, old_get_fn, prefab, needed, crafting_items)
    if needed <= 0 then
        return 0
    end
    local collected = 0
    local items = old_get_fn(inv, prefab, needed)
    if items ~= nil then
        for item_inst, cnt in pairs(items) do
            if item_inst ~= nil and item_inst:IsValid() and cnt > 0 then
                crafting_items[item_inst] = (crafting_items[item_inst] or 0) + cnt
                collected = collected + cnt
            end
        end
    end
    return collected
end

-- 按配置的消耗优先顺序收集制作材料
function NearbyCrafting.GetCraftingIngredient(inv, old_get_fn, prefab, amount)
    local player = inv.inst
    local snapshot = NearbyCrafting.GetNearbySnapshot(player, false)
    local priority = active_config.consume_priority or DEFAULT_CONFIG.consume_priority

    local crafting_items = {}
    local total = 0

    local order
    if priority == "ground_first" then
        order = { "ground", "chest", "player" }
    elseif priority == "chest_first" then
        order = { "chest", "ground", "player" }
    else
        order = { "player", "chest", "ground" }
    end

    for _, src in ipairs(order) do
        local remaining = amount - total
        if remaining <= 0 then
            break
        end
        if src == "player" then
            total = total + CollectFromPlayer(inv, old_get_fn, prefab, remaining, crafting_items)
        elseif src == "chest" then
            total = total + CollectFromNearbyContainers(snapshot, prefab, remaining, crafting_items)
        elseif src == "ground" then
            total = total + CollectFromGroundItems(snapshot, prefab, remaining, crafting_items)
        end
    end

    return crafting_items
end

-- 安全移除单件制作消耗材料（统一处理地面物品、未打开/已打开容器、玩家自身）
function NearbyCrafting.RemoveItemForCrafting(inv, old_remove_fn, item, wholestack, checkallcontainers)
    local player = inv.inst
    NearbyCrafting.InvalidateCache(player)

    if item == nil or not item:IsValid() then
        return old_remove_fn(inv, item, wholestack, checkallcontainers)
    end

    local invitem = item.components and item.components.inventoryitem or nil
    local owner = invitem and invitem.owner or nil

    -- 情况 1：地面物品（无 owner）
    if owner == nil then
        local dec_stack = not wholestack
            and item.components.stackable ~= nil
            and item.components.stackable:IsStack()
            and item.components.stackable:StackSize() > 1
        if dec_stack then
            return item.components.stackable:Get()
        end
        return item
    end

    -- 情况 2：位于某个容器（附近未打开箱子、已打开箱子、宠物箱、地上背包、船舱、共享根箱、或玩家穿戴背包）
    -- 直接调用该容器自身的 RemoveItem，同时顺带规避原版背背包时无法清空已打开箱子最后一件物品的缺陷
    if owner ~= player and owner:IsValid() and owner.components ~= nil and owner.components.container ~= nil then
        return owner.components.container:RemoveItem(item, wholestack)
    end

    -- 情况 3：位于玩家主物品栏 / 鼠标手持 / 装备栏，走原版逻辑
    return old_remove_fn(inv, item, wholestack, checkallcontainers)
end

-- 按名称扣除指定数量材料（主要供哈姆雷特 Shopper:PayMoney 扣除呼噜币时使用）
local function ConsumeFromNearbyContainers(snapshot, prefab, needed)
    if needed <= 0 then
        return 0
    end
    local consumed = 0
    for _, entry in ipairs(snapshot.containers) do
        if entry.ent:IsValid() and entry.container ~= nil then
            local got = entry.container:ConsumeByName(prefab, needed - consumed)
            consumed = consumed + (got or 0)
            if consumed >= needed then
                break
            end
        end
    end
    return consumed
end

local function ConsumeFromGroundItems(snapshot, prefab, needed)
    if needed <= 0 then
        return 0
    end
    local consumed = 0
    for _, entry in ipairs(snapshot.ground_items) do
        local item = entry.item
        if entry.prefab == prefab and item ~= nil and item:IsValid() then
            local left = needed - consumed
            if item.components.stackable ~= nil then
                local sz = item.components.stackable:StackSize()
                if sz > left then
                    item.components.stackable:SetStackSize(sz - left)
                    consumed = consumed + left
                else
                    consumed = consumed + sz
                    item:Remove()
                end
            else
                consumed = consumed + 1
                item:Remove()
            end
            if consumed >= needed then
                break
            end
        end
    end
    return consumed
end

function NearbyCrafting.ConsumeByNameForCrafting(inv, old_count_fn, old_consume_fn, prefab, amount, checkallcontainers)
    local player = inv.inst
    NearbyCrafting.InvalidateCache(player)

    local snapshot = NearbyCrafting.GetNearbySnapshot(player, true)
    local priority = active_config.consume_priority or DEFAULT_CONFIG.consume_priority

    local order
    if priority == "ground_first" then
        order = { "ground", "chest", "player" }
    elseif priority == "chest_first" then
        order = { "chest", "ground", "player" }
    else
        order = { "player", "chest", "ground" }
    end

    local remaining = amount
    for _, src in ipairs(order) do
        if remaining <= 0 then
            break
        end
        if src == "player" then
            local player_has = old_count_fn(inv, prefab, checkallcontainers) or 0
            local take = math.min(player_has, remaining)
            if take > 0 then
                old_consume_fn(inv, prefab, take, checkallcontainers)
                remaining = remaining - take
            end
        elseif src == "chest" then
            remaining = remaining - ConsumeFromNearbyContainers(snapshot, prefab, remaining)
        elseif src == "ground" then
            remaining = remaining - ConsumeFromGroundItems(snapshot, prefab, remaining)
        end
    end

    NearbyCrafting.InvalidateCache(player)
end

-- 计算附近可用材料的稳定摘要签名（用于低开销检测是否需要刷新制作栏 UI）
function NearbyCrafting.ComputeSignature(player)
    local snapshot = NearbyCrafting.GetNearbySnapshot(player, true)
    local counts = snapshot.counts

    local keys = {}
    for prefab, cnt in pairs(counts) do
        if cnt > 0 then
            table.insert(keys, prefab)
        end
    end
    if #keys == 0 then
        return ""
    end

    table.sort(keys)
    local parts = {}
    for i, prefab in ipairs(keys) do
        parts[i] = prefab .. ":" .. tostring(counts[prefab])
    end
    return table.concat(parts, ";")
end

-- 检测附近材料变化并在有变动时通知制作栏刷新
function NearbyCrafting.CheckAndRefreshUI(player, force_refresh_event)
    if player == nil or not player:IsValid() then
        return
    end
    if player.HUD == nil then
        return
    end
    local sig = NearbyCrafting.ComputeSignature(player)
    if force_refresh_event or sig ~= player._nearby_crafting_sig then
        player._nearby_crafting_sig = sig
        player:PushEvent("refreshcrafting")
    end
end

return NearbyCrafting
