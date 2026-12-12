name = "附近取材制作"
description = "无需反复开关箱子、满地捡拾，也无需紧贴科技/魔法机器站立：制作物品时可直接利用附近范围内的储物容器（木箱、冰箱、切斯特/鹈鹕/鸟箱、船舱、地上背包、哈姆雷特根箱等）、地面散落材料，并同步扩大附近科技与魔法机器的使用范围（多台机器科技树自动合并，互不冲突）。\n\n默认搜索半径：3 格地皮（12 世界单位，科技/魔法区与周边箱子全覆盖）。\n消耗优先级排序（v1.2.0）：支持为「地面 / 箱子 / 宠物箱 / 人物」分别设置 1~4 优先级（数字越小越优先，同级按默认序），默认顺序为：地面(1) → 箱子(2) → 宠物箱(3) → 人物(4)。\n内置全 DLC 安全保护：自动排除烹饪锅、熔炉、打包纸、传送台、燃烧容器、陷阱箱、已布置陷阱地雷及哈姆雷特商店商品，严格隔离室内外房间。\n\n兼容本体 / 巨人国 / 海难 / 哈姆雷特。"
author = "fuliez"
version = "1.2.0"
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
        name = "priority_ground",
        label = "优先级·地面",
        options =
        {
            { description = "1 (最优先)", data = 1 },
            { description = "2 (次优先)", data = 2 },
            { description = "3 (靠后)", data = 3 },
            { description = "4 (最后)", data = 4 },
        },
        default = 1,
    },
    {
        name = "priority_chest",
        label = "优先级·箱子",
        options =
        {
            { description = "1 (最优先)", data = 1 },
            { description = "2 (次优先)", data = 2 },
            { description = "3 (靠后)", data = 3 },
            { description = "4 (最后)", data = 4 },
        },
        default = 2,
    },
    {
        name = "priority_pet",
        label = "优先级·宠物箱",
        options =
        {
            { description = "1 (最优先)", data = 1 },
            { description = "2 (次优先)", data = 2 },
            { description = "3 (靠后)", data = 3 },
            { description = "4 (最后)", data = 4 },
        },
        default = 3,
    },
    {
        name = "priority_player",
        label = "优先级·人物",
        options =
        {
            { description = "1 (最优先)", data = 1 },
            { description = "2 (次优先)", data = 2 },
            { description = "3 (靠后)", data = 3 },
            { description = "4 (最后)", data = 4 },
        },
        default = 4,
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
