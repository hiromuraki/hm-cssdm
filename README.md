# hm-cssdm

[![release](https://img.shields.io/github/v/release/hiromuraki/hm-cssdm)](https://github.com/hiromuraki/hm-cssdm/releases/latest)
[![license](https://img.shields.io/github/license/hiromuraki/hm-cssdm)](LICENSE)

Counter-Strike: Source 死斗服务器使用的 SourceMod 插件集，配合 [hm-gamesrv/counter-strike-source](https://github.com/hm-gamesrv/counter-strike-source) 镜像部署。

## 插件

| 源文件 | 插件名 | 功能 |
| --- | --- | --- |
| `hm_cssdm.sp` | HM CSS DM | 自动复活、智能/随机出生点、重生保护、禁用购买、禁止丢枪、移除 C4 |
| `hm_weapon_menu.sp` | HM Weapon Menu | 武器选择菜单，复活后自动装备上次选择 |
| `hm_kill_reward.sp` | HM Kill Reward | 击杀回满弹药并回复生命值、护甲 |
| `hm_spawn_armor.sp` | HM Spawn Armor | 出生给予护甲或护甲加头盔 |
| `hm_weapon_cleanup.sp` | HM Weapon Cleanup | 清除地图初始武器与玩家掉落的武器 |

## 目录结构

```
cstrike/
├── addons/sourcemod/
│   ├── scripting/hm_*.sp              插件源码
│   └── translations/hm_*.phrases.txt  翻译
└── cfg/sourcemod/hm_cssdm/spawns/     地图出生点
```

## 依赖

| 项 | 要求 |
| --- | --- |
| SourceMod | 1.12 及以上 |
| include | 仅 `sourcemod`、`cstrike`、`sdktools`、`sdkhooks`，均为 SourceMod 自带 |

## 构建

CI 由 `.github/workflows/build.yml` 定义：`rumblefrog/setup-sp` 安装 SourcePawn 编译器，逐个编译 `scripting/*.sp`，把 `cstrike/`、`README.md`、`LICENSE` 打成 `hm-cssdm.zip`。

| 触发 | 行为 |
| --- | --- |
| `pull_request`、`workflow_dispatch` | 编译并上传 artifact `hm-cssdm` |
| `push` 到 `main` | 额外打 tag 并发布 release |

tag 形如 `v2026.12.10-1`：日期取 `Asia/Shanghai`，末段为当日第几次构建，按当日已有 tag 递增。zip 解压后直接合并 `cstrike/` 到服务端同名目录。

插件版本不写死在源码中：`myinfo.version` 取 `PLUGIN_VERSION` 宏，CI 编译时注入本次发布 tag，`sm plugins list` 显示的即为发布版本；未注入时显示 `dev`。

本地编译：

```bash
spcomp cstrike/addons/sourcemod/scripting/hm_cssdm.sp PLUGIN_VERSION='"dev"' -o hm_cssdm.smx
```

## 安装

将仓库的 `cstrike/` 合并进服务端 `cstrike/` 目录，重启服务端或在控制台执行 `sm plugins load hm_cssdm`。

## 配置

插件通过 `AutoExecConfig` 在首次加载时生成 `cfg/sourcemod/*.cfg`，默认值与源码一致。

| cvar | 插件 | 默认值 | 范围 | 说明 |
| --- | --- | --- | --- | --- |
| `sm_dm_random_spawn` | hm_cssdm | 1 | 0–1 | 1 从出生点文件随机选点，0 使用智能选点 |
| `sm_dm_spawn_delay` | hm_cssdm | 1.0 | 0.1–30 | 死亡后复活延迟（秒） |
| `sm_dm_spawn_protect` | hm_cssdm | 3.0 | 0–30 | 重生保护时长（秒），移动或开火立即解除 |
| `sm_dm_spawn_armor` | hm_spawn_armor | 1 | 0–2 | 0 无、1 护甲、2 护甲加头盔 |
| `sm_dm_ammo_refill` | hm_kill_reward | 1 | 0–1 | 击杀后是否补满弹药 |
| `sm_dm_health_refill` | hm_kill_reward | 25 | 0–100 | 击杀后回复生命值 |
| `sm_dm_headshot_health` | hm_kill_reward | 15 | 0–100 | 爆头额外回复生命值 |
| `sm_dm_armor_refill` | hm_kill_reward | 25 | 0–100 | 击杀后回复护甲 |

## 命令

| 命令 | 插件 | 说明 |
| --- | --- | --- |
| `sm_weaponmenu`、`weapon_menu` | hm_weapon_menu | 打开武器菜单，仅存活时可用 |

## 出生点数据

`cfg/sourcemod/hm_cssdm/spawns/<地图>.txt` 收录 59 张地图的出生点，**坐标数据来自原 CS:S Deathmatch（[CSSDM](https://github.com/alliedmodders/cssdm)）随附的出生点文件**，行格式沿用其六列纯文本 `x y z pitch yaw roll`，每行一个出生点。

加载规则：

1. 按当前地图名查找同名文件，单文件最多读取 256 个点。
2. 文件缺失或为空时回落到智能选点。
3. 选点会排除距离敌人过近（300 units 内）与被玩家占用（180 units 内）的位置。

## 许可

GPL-3.0，全文见 [LICENSE](LICENSE)。
