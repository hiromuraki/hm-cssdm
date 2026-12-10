#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <cstrike>
#include <sdktools>
#include <sdkhooks>

#if !defined PLUGIN_VERSION
#define PLUGIN_VERSION "dev"
#endif

// 智能出生点参数（内部参数，不暴露为 cvar）
#define SMART_SPAWN_ENABLED       1         // 0=关闭智能选点，1=开启
#define SMART_SPAWN_MIN_DIST      300.0     // 与最近敌人的距离下限（units），低于此排除
#define SMART_SPAWN_PENALTY_RANGE 600.0     // 人堆判定半径（units），半径内每个敌人扣分
#define SMART_SPAWN_OCCUPY_DIST   180.0     // 出生点被其他玩家占用判定距离（units）
#define SMART_SPAWN_CROWD_PENALTY 100.0     // 半径内每个敌人扣除的分数
// 重生保护期间玩家模型的透明度（255=不透明，数值越低越透明）
#define SPAWN_PROTECT_ALPHA       128
// 入队后出生轮询：间隔和最大次数（0.5s * 8 = 4s 兜底强制复活）
#define JOIN_SPAWN_POLL_INTERVAL 0.5
#define JOIN_SPAWN_MAX_TRIES     8
// 预设出生点最大数量（同 cssdm）
#define MAX_PRESET_SPAWNS        256
// 预设出生点选点时的最小玩家间距（units）
#define PRESET_SPAWN_MIN_DIST    600.0

// 防止同一玩家在一次死亡中触发多个复活定时器
bool g_bPendingRespawn[MAXPLAYERS + 1];

ConVar g_cvarSpawnDelay;     // 复活延迟（秒）
ConVar g_cvarSpawnProtect;   // 重生保护时长（秒）
ConVar g_cvarRandomSpawn;    // 随机位置重生：0=关闭，1=开启

// 玩家运行时状态（仅保存在内存中，断线后重置）
enum struct PlayerState
{
	bool bSpawnProtected;     // 是否处于重生保护
	float fProtectionUntil;   // 重生保护到期时间（GetGameTime）
	Handle hProtectionTimer;  // 重生保护到期定时器句柄
	Handle hJoinPollTimer;    // 入队出生轮询定时器句柄
	int iJoinPollTries;       // 入队出生轮询已尝试次数
}

PlayerState g_PlayerState[MAXPLAYERS + 1];

// 预设出生点（cfg/sourcemod/hm_cssdm/spawns/<map>.txt，格式同 cssdm：x y z pitch yaw roll）
float g_fPresetSpawns[MAX_PRESET_SPAWNS][3];
float g_fPresetAngles[MAX_PRESET_SPAWNS][3];
int g_iPresetSpawnCount;

public Plugin myinfo =
{
	name = "HM CSS DM",
	author = "Codex",
	description = "CS:S 死亡竞赛：自动复活、智能/随机出生点、重生保护、禁止丢枪、禁用购买、移除C4",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	HookEvent("player_death", Event_PlayerDeath);
	HookEvent("player_spawn", Event_PlayerSpawn);
	HookEvent("player_team", Event_PlayerTeam);

	// 禁止玩家使用 drop 命令丢枪
	AddCommandListener(Command_Drop, "drop");

	// 插件级禁用购买：拦截所有购买相关命令（mp_buytime 0 之外的兜底）
	AddCommandListener(Command_BlockBuy, "buyequip");
	AddCommandListener(Command_BlockBuy, "buy");
	AddCommandListener(Command_BlockBuy, "buyammo1");
	AddCommandListener(Command_BlockBuy, "buyammo2");
	AddCommandListener(Command_BlockBuy, "autobuy");
	AddCommandListener(Command_BlockBuy, "rebuy");

	// 配置项
	// AutoExecConfig 不会自动创建子目录，先确保目录存在
	CreateDirectory("cfg/sourcemod/hm_cssdm", 3);

	g_cvarSpawnDelay = CreateConVar("sm_dm_spawn_delay", "1.0", "玩家死亡后延迟多久复活（秒）", FCVAR_NOTIFY, true, 0.1, true, 30.0);
	g_cvarSpawnProtect = CreateConVar("sm_dm_spawn_protect", "3.0", "重生保护时长（秒），0=关闭；保护期间移动或开火会立即解除无敌", FCVAR_NOTIFY, true, 0.0, true, 30.0);
	g_cvarRandomSpawn = CreateConVar("sm_dm_random_spawn", "1", "随机位置重生：0=关闭（使用智能选点），1=开启（从 cfg/sourcemod/hm_cssdm/spawns/<地图>.txt 随机选点）", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	AutoExecConfig(true, "hm_cssdm", "sourcemod/hm_cssdm");

	// 强制 DM 相关服务器变量
	ConVar cvarIgnoreRoundWin = FindConVar("mp_ignore_round_win_conditions");
	if (cvarIgnoreRoundWin != null)
	{
		cvarIgnoreRoundWin.SetInt(1);
		HookConVarChange(cvarIgnoreRoundWin, OnIgnoreRoundWinChanged);
	}

}

public void OnClientDisconnect(int client)
{
	// 玩家掉线时清空状态，防止客户端索引被新玩家复用时残留脏标记，
	// 导致新玩家被杀后跳过复活定时器
	ResetClientState(client);
}

public void OnClientPutInServer(int client)
{
	// 新玩家加入时也从干净状态开始（覆盖上一任玩家留下的任何残留状态）
	ResetClientState(client);

	SDKHook(client, SDKHook_OnTakeDamage, OnTakeDamage);
}

void ResetClientState(int client)
{
	EndSpawnProtection(client);
	g_bPendingRespawn[client] = false;

	if (g_PlayerState[client].hJoinPollTimer != null)
	{
		KillTimer(g_PlayerState[client].hJoinPollTimer);
		g_PlayerState[client].hJoinPollTimer = null;
	}
	g_PlayerState[client].iJoinPollTries = 0;
}

public void OnMapStart()
{
	// 地图切换时再次强制 DM 规则（防止地图/服务器配置覆盖）
	ForceDMConvars();

	// 加载预设出生点（cfg/sourcemod/hm_cssdm/spawns/<地图>.txt）
	LoadPresetSpawns();

}

public void OnConfigsExecuted()
{
	// 服务器配置执行后再强制一次
	ForceDMConvars();
}

void ForceDMConvars()
{
	ConVar cvarIgnoreRoundWin = FindConVar("mp_ignore_round_win_conditions");
	if (cvarIgnoreRoundWin != null)
	{
		cvarIgnoreRoundWin.SetInt(1);
	}

	ConVar cvarBuyTime = FindConVar("mp_buytime");
	if (cvarBuyTime != null)
	{
		cvarBuyTime.SetFloat(0.0);
	}

}

public void OnIgnoreRoundWinChanged(ConVar convar, const char[] oldValue, const char[] newValue)
{
	if (StringToInt(newValue) != 1)
	{
		convar.SetInt(1);
	}
}

// ---------- 自动复活 ----------

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int userid = event.GetInt("userid");
	int client = GetClientOfUserId(userid);

	if (client == 0 || !IsClientInGame(client))
	{
		return;
	}

	if (!g_bPendingRespawn[client])
	{
		g_bPendingRespawn[client] = true;

		// 用 userid 而不是 client 索引，避免定时器触发前客户端断开/索引被复用
		CreateTimer(GetConVarFloat(g_cvarSpawnDelay), Timer_Respawn, userid);
	}

}

public Action Timer_Respawn(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0)
	{
		return Plugin_Stop;
	}

	g_bPendingRespawn[client] = false;

	// 复活前再次校验状态：仍在游戏、已死亡、且不属于观察者
	if (!IsClientInGame(client) || IsPlayerAlive(client) || GetClientTeam(client) <= CS_TEAM_SPECTATOR)
	{
		return Plugin_Stop;
	}

	SpawnPlayerAtSafeSpot(client);
	PrintToServer("[HM CSS DM] %N has been respawned.", client);

	return Plugin_Stop;
}

// ---------- 入队出生兜底（轮询等待角色选择，超时强制复活） ----------

public void Event_PlayerTeam(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client == 0 || !IsClientInGame(client) || event.GetInt("disconnect") != 0 || IsFakeClient(client))
	{
		return;
	}

	int team = event.GetInt("team");
	if (team != CS_TEAM_T && team != CS_TEAM_CT)
	{
		return;
	}

	// 已经在游戏里活着，说明原生流程正常出生，无需兜底
	if (IsPlayerAlive(client))
	{
		return;
	}

	// 已有轮询在跑，避免重复启动
	if (g_PlayerState[client].hJoinPollTimer != null)
	{
		return;
	}

	// 玩家选队完成但尚未出生（可能还在角色选择界面，或回合进行中不安排出生）：
	// 启动轮询，给足时间完成角色选择；超时仍未出生才强制复活
	g_PlayerState[client].iJoinPollTries = 0;
	g_PlayerState[client].hJoinPollTimer = CreateTimer(
		JOIN_SPAWN_POLL_INTERVAL,
		Timer_PollJoinerSpawn,
		GetClientUserId(client),
		TIMER_REPEAT);
}

public Action Timer_PollJoinerSpawn(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || !IsClientInGame(client))
	{
		// 玩家已断开：清掉残留句柄，避免之后 KillTimer 已关闭的句柄
		for (int i = 1; i <= MaxClients; i++)
		{
			if (g_PlayerState[i].hJoinPollTimer == timer)
			{
				g_PlayerState[i].hJoinPollTimer = null;
				break;
			}
		}
		return Plugin_Stop;
	}

	// 已出生：原生流程完成，停止轮询
	if (IsPlayerAlive(client))
	{
		g_PlayerState[client].hJoinPollTimer = null;
		return Plugin_Stop;
	}

	// 已不在可玩队伍（换回观战等）：停止轮询
	int team = GetClientTeam(client);
	if (team != CS_TEAM_T && team != CS_TEAM_CT)
	{
		g_PlayerState[client].hJoinPollTimer = null;
		return Plugin_Stop;
	}

	g_PlayerState[client].iJoinPollTries++;
	if (g_PlayerState[client].iJoinPollTries >= JOIN_SPAWN_MAX_TRIES)
	{
		// 超时仍未出生：兜底强制复活（含智能选点）
		g_PlayerState[client].hJoinPollTimer = null;
		SpawnPlayerAtSafeSpot(client);
		PrintToServer("[HM CSS DM] %N force-spawned after team join.", client);
		return Plugin_Stop;
	}

	return Plugin_Continue;
}

// ---------- 预设出生点（cfg/sourcemod/hm_cssdm/spawns/<地图>.txt） ----------

void LoadPresetSpawns()
{
	g_iPresetSpawnCount = 0;

	char map[64];
	GetCurrentMap(map, sizeof(map));

	char path[PLATFORM_MAX_PATH];
	BuildPath(Path_SM, path, sizeof(path), "../../cfg/sourcemod/hm_cssdm/spawns/%s.txt", map);

	if (!FileExists(path))
	{
		return;
	}

	File file = OpenFile(path, "rt");
	if (file == null)
	{
		return;
	}

	char buffer[255];
	char parts[6][32];
	int partCount;

	while (!file.EndOfFile() && g_iPresetSpawnCount < MAX_PRESET_SPAWNS)
	{
		if (!file.ReadLine(buffer, sizeof(buffer)))
		{
			break;
		}

		TrimString(buffer);
		if (buffer[0] == '\0')
		{
			continue;
		}

		partCount = ExplodeString(buffer, " ", parts, 6, sizeof(parts[]));
		if (partCount < 6)
		{
			continue;
		}

		g_fPresetSpawns[g_iPresetSpawnCount][0] = StringToFloat(parts[0]);
		g_fPresetSpawns[g_iPresetSpawnCount][1] = StringToFloat(parts[1]);
		g_fPresetSpawns[g_iPresetSpawnCount][2] = StringToFloat(parts[2]);
		g_fPresetAngles[g_iPresetSpawnCount][0] = StringToFloat(parts[3]);
		g_fPresetAngles[g_iPresetSpawnCount][1] = StringToFloat(parts[4]);
		g_fPresetAngles[g_iPresetSpawnCount][2] = StringToFloat(parts[5]);
		g_iPresetSpawnCount++;
	}

	delete file;

	PrintToServer("[HM CSS DM] Loaded %d preset spawns for %s.", g_iPresetSpawnCount, map);
}

bool TeleportToRandomPresetSpawn(int client)
{
	if (g_iPresetSpawnCount <= 0)
	{
		return false;
	}

	// 从随机起点开始，找第一个附近没有其他玩家的点（占用排他）
	int startPoint = GetRandomInt(0, g_iPresetSpawnCount - 1);
	int checked = 0;
	int index = startPoint;

	while (checked < g_iPresetSpawnCount)
	{
		bool occupied = false;

		for (int i = 1; i <= MaxClients; i++)
		{
			if (i == client || !IsClientInGame(i) || !IsPlayerAlive(i))
			{
				continue;
			}

			float playerPos[3];
			GetClientAbsOrigin(i, playerPos);
			if (GetVectorDistance(g_fPresetSpawns[index], playerPos) < PRESET_SPAWN_MIN_DIST)
			{
				occupied = true;
				break;
			}
		}

		if (!occupied)
		{
			TeleportEntity(client, g_fPresetSpawns[index], g_fPresetAngles[index], NULL_VECTOR);
			return true;
		}

		checked++;
		index++;
		if (index >= g_iPresetSpawnCount)
		{
			index = 0;
		}
	}

	return false;
}

// ---------- 智能出生点（占用排他 + 距离打分） ----------

void SpawnPlayerAtSafeSpot(int client)
{
	// 先让引擎完成标准出生流程（模型/武器/属性初始化）
	CS_RespawnPlayer(client);

#if SMART_SPAWN_ENABLED
	if (!IsClientInGame(client) || !IsPlayerAlive(client))
	{
		return;
	}

	int team = GetClientTeam(client);
	if (team != CS_TEAM_T && team != CS_TEAM_CT)
	{
		return;
	}

	// 随机位置重生：开启且当前地图有预设出生点文件时优先使用
	if (GetConVarBool(g_cvarRandomSpawn) && g_iPresetSpawnCount > 0)
	{
		if (TeleportToRandomPresetSpawn(client))
		{
			return;
		}
		// 预设点全部被占用时回退引擎出生点（下方逻辑继续）
	}

	char spawnClass[64];
	if (team == CS_TEAM_T)
	{
		strcopy(spawnClass, sizeof(spawnClass), "info_player_terrorist");
	}
	else
	{
		strcopy(spawnClass, sizeof(spawnClass), "info_player_counterterrorist");
	}

	int bestEnt = -1;
	float bestScore = -1.0;

	// 枚举本方出生点
	int ent = -1;
	while ((ent = FindEntityByClassname(ent, spawnClass)) != -1)
	{
		if (!IsValidEntity(ent))
		{
			continue;
		}

		float spawnOrigin[3];
		GetEntPropVector(ent, Prop_Send, "m_vecOrigin", spawnOrigin);

		// 占用排他：附近有其他存活玩家（含队友）的点跳过，自己不算
		bool occupied = false;
		for (int i = 1; i <= MaxClients; i++)
		{
			if (i == client || !IsClientInGame(i) || !IsPlayerAlive(i))
			{
				continue;
			}

			float playerPos[3];
			GetClientAbsOrigin(i, playerPos);
			if (GetVectorDistance(spawnOrigin, playerPos) < SMART_SPAWN_OCCUPY_DIST)
			{
				occupied = true;
				break;
			}
		}
		if (occupied)
		{
			continue;
		}

		// 距离打分：最近敌人越远越好，范围内敌人越少越好
		float nearestEnemy = 99999.0;
		int enemiesInRange = 0;

		for (int i = 1; i <= MaxClients; i++)
		{
			// 统一策略：场上所有其他存活玩家都视为威胁（不区分队伍）
			if (i == client || !IsClientInGame(i) || !IsPlayerAlive(i))
			{
				continue;
			}

			float enemyPos[3];
			GetClientAbsOrigin(i, enemyPos);

			float dist = GetVectorDistance(spawnOrigin, enemyPos);
			if (dist < nearestEnemy)
			{
				nearestEnemy = dist;
			}
			if (dist < SMART_SPAWN_PENALTY_RANGE)
			{
				enemiesInRange++;
			}
		}

		// 最近敌人过近：复活即暴毙，直接排除
		if (nearestEnemy < SMART_SPAWN_MIN_DIST)
		{
			continue;
		}

		// 基础分取最近敌人距离，人堆扣分，加小随机避免总是选同一个点
		float score = nearestEnemy
			- enemiesInRange * SMART_SPAWN_CROWD_PENALTY
			+ GetRandomFloat(0.0, 50.0);

		if (score > bestScore)
		{
			bestScore = score;
			bestEnt = ent;
		}
	}

	// 所有点都被排除时回退引擎默认出生点
	if (bestEnt == -1)
	{
		return;
	}

	float origin[3], angles[3];
	GetEntPropVector(bestEnt, Prop_Send, "m_vecOrigin", origin);
	GetEntPropVector(bestEnt, Prop_Send, "m_angRotation", angles);
	TeleportEntity(client, origin, angles, NULL_VECTOR);
#endif
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client == 0 || !IsClientInGame(client))
	{
		return;
	}

	// 兜底：只要玩家实际出生了，任何待复活的标记都作废，避免后续死亡被跳过
	g_bPendingRespawn[client] = false;

	// 重生保护：复活后移动或开火前有无敌时间
	StartSpawnProtection(client);

	// DM 模式移除 C4（T 阵营出生默认携带炸弹）
	RemoveC4(client);
}

// ---------- 重生保护 ----------

void StartSpawnProtection(int client)
{
	float duration = GetConVarFloat(g_cvarSpawnProtect);
	if (duration <= 0.0)
	{
		return;
	}

	// 先清掉旧保护定时器，避免旧定时器到期误关新一轮保护
	EndSpawnProtection(client);

	g_PlayerState[client].bSpawnProtected = true;
	g_PlayerState[client].fProtectionUntil = GetGameTime() + duration;

	g_PlayerState[client].hProtectionTimer = CreateTimer(duration, Timer_ProtectionExpired, GetClientUserId(client));

	// 出生流程会重置渲染状态，延迟一帧后再应用半透明
	CreateTimer(0.1, Timer_ApplyProtectionVisual, GetClientUserId(client));
}

public Action Timer_ApplyProtectionVisual(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || !IsClientInGame(client) || !g_PlayerState[client].bSpawnProtected)
	{
		return Plugin_Stop;
	}

	// 半透明效果提示无敌状态
	SetEntityRenderMode(client, RENDER_TRANSCOLOR);
	SetEntityRenderColor(client, 255, 255, 255, SPAWN_PROTECT_ALPHA);

	return Plugin_Stop;
}

public Action Timer_ProtectionExpired(Handle timer, int userid)
{
	int client = GetClientOfUserId(userid);
	if (client == 0 || !IsClientInGame(client))
	{
		return Plugin_Stop;
	}

	// 只有当前挂着的定时器确实是这个才解除（旧定时器已在新一轮保护启动时被清除）
	if (g_PlayerState[client].hProtectionTimer == timer)
	{
		g_PlayerState[client].hProtectionTimer = null;
		g_PlayerState[client].bSpawnProtected = false;
		g_PlayerState[client].fProtectionUntil = 0.0;

		// 恢复不透明
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}

	return Plugin_Stop;
}

void EndSpawnProtection(int client)
{
	if (g_PlayerState[client].hProtectionTimer != null)
	{
		KillTimer(g_PlayerState[client].hProtectionTimer);
		g_PlayerState[client].hProtectionTimer = null;
	}

	g_PlayerState[client].bSpawnProtected = false;
	g_PlayerState[client].fProtectionUntil = 0.0;

	// 恢复不透明
	if (client >= 1 && client <= MaxClients && IsClientInGame(client))
	{
		SetEntityRenderMode(client, RENDER_NORMAL);
		SetEntityRenderColor(client, 255, 255, 255, 255);
	}
}

public Action OnPlayerRunCmd(int client, int &buttons, int &impulse, float vel[3], float angles[3], int &weapon, int &subtype, int &cmdnum, int &tickcount, int &seed, int mouse[2])
{
	// 保护期间只要按下移动键或开火键，立即解除无敌
	if (g_PlayerState[client].bSpawnProtected)
	{
		const int BREAK_BUTTONS = IN_FORWARD | IN_BACK | IN_MOVELEFT | IN_MOVERIGHT | IN_ATTACK | IN_JUMP;
		if ((buttons & BREAK_BUTTONS) != 0)
		{
			EndSpawnProtection(client);
		}
	}

	return Plugin_Continue;
}

public Action OnTakeDamage(int victim, int &attacker, int &inflictor, float &damage, int &damagetype, int &weapon, float damageForce[3], float damagePosition[3], int damagecustom)
{
	// 重生保护期间免疫一切伤害
	if (victim >= 1 && victim <= MaxClients && g_PlayerState[victim].bSpawnProtected)
	{
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

void RemoveC4(int client)
{
	int c4 = GetPlayerWeaponSlot(client, CS_SLOT_C4);
	if (c4 != -1)
	{
		RemovePlayerItem(client, c4);
		AcceptEntityInput(c4, "Kill");
	}
}

// ---------- 禁止丢枪 ----------

public Action Command_Drop(int client, const char[] command, int argc)
{
	// 只拦截游戏内客户端，不影响服务器控制台
	if (client >= 1 && client <= MaxClients && IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	return Plugin_Continue;
}

// ---------- 禁用购买 ----------

public Action Command_BlockBuy(int client, const char[] command, int argc)
{
	// 只拦截游戏内客户端，不影响服务器控制台
	if (client >= 1 && client <= MaxClients && IsClientInGame(client))
	{
		return Plugin_Handled;
	}

	return Plugin_Continue;
}
