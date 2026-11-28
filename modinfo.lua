name = "附近取材制作"
description = "无需反复开关箱子、满地捡拾，也无需紧贴科技/魔法机器站立：制作物品时可直接利用附近范围内的储物容器（木箱、冰箱、切斯特、船舱、地上背包、哈姆雷特根箱等）、地面散落材料，并同步扩大附近科技与魔法机器的使用范围（多台机器科技树自动合并，互不冲突）。\n\n默认搜索半径：3 格地皮（12 世界单位，科技/魔法区与周边几排箱子全覆盖）。\n默认消耗顺序：玩家身上（背包/物品栏）→ 附近箱子 → 附近地面，均可在配置中自由调整。\n内置全 DLC 安全保护：自动排除烹饪锅、熔炉、打包纸、传送台、燃烧/烧毁容器、未触发陷阱箱、已布置陷阱地雷及哈姆雷特商店展柜商品，严格隔离室内外不同房间。\n\n兼容本体 / 巨人国 / 海难 / 哈姆雷特。"
author = "fuliez"
version = "1.1.0"
forumthread = ""

-- 饥荒单机版（含 WeGame / Steam 全 DLC）固定为 API Version 6
api_version = 6

dont_starve_compatible = true
reign_of_giants_compatible = true
shipwrecked_compatible = true
hamlet_compatible = true

icon_atlas = "modicon.xml"
icon = "modicon.tex"

configuration_options =
{
    {
        name = "search_radius",
        label = "搜索范围",
        options =
        {
            { description = "1.5格 (6)", data = 6 },
            { description = "2格 (8)", data = 8 },
            { description = "3格 (12 推荐)", data = 12 },
            { description = "4格 (16)", data = 16 },
            { description = "5格 (20)", data = 20 },
        },
        default = 12,
    },
    {
        name = "consume_priority",
        label = "材料消耗顺序",
        options =
        {
            { description = "身上→箱子→地面", data = "player_first" },
            { description = "地面→箱子→身上", data = "ground_first" },
            { description = "箱子→地面→身上", data = "chest_first" },
        },
        default = "player_first",
    },
    {
        name = "container_scope",
        label = "附近容器范围",
        options =
        {
            { description = "全部储物容器", data = "all" },
            { description = "箱子与跟随宠物", data = "chest_and_pet" },
            { description = "仅固定箱子冰箱", data = "chest_only" },
            { description = "关闭(仅地面)", data = "none" },
        },
        default = "all",
    },
    {
        name = "include_ground",
        label = "使用地面物品",
        options =
        {
            { description = "开启", data = true },
            { description = "关闭", data = false },
        },
        default = true,
    },
    {
        name = "extend_tech_range",
        label = "扩大科技魔法范围",
        options =
        {
            { description = "开启(同搜索范围)", data = true },
            { description = "关闭(原版贴身)", data = false },
        },
        default = true,
    },
}
