#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>
#include <sdkhooks>

#if !defined PLUGIN_VERSION
#define PLUGIN_VERSION "dev"
#endif

// 死亡后延迟多久清理掉落武器（秒），确保武器已全部落地
#define DROP_CLEANUP_DELAY 0.1

public Plugin myinfo =
{
	name = "HM Weapon Cleanup",
	author = "HiroMuraki / DeepSeek",
	description = "清除地图初始武器与掉落武器，避免武器堆积",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	HookEvent("player_death", Event_PlayerDeath);
}

public void OnEntityCreated(int entity, const char[] classname)
{
	// 所有新创建的实体都挂上 SpawnPost，武器类实体会在生成后一帧内被检查清理
	if (entity <= MaxClients)
	{
		return;
	}

	SDKHook(entity, SDKHook_SpawnPost, OnWeaponSpawned);
}

public void OnWeaponSpawned(int entity)
{
	// 等一帧再检查，确保 classname 与 owner 都已设置
	RequestFrame(Frame_CheckWeapon, entity);
}

void Frame_CheckWeapon(int entity)
{
	if (!IsValidEntity(entity))
	{
		return;
	}

	char classname[64];
	GetEntityClassname(entity, classname, sizeof(classname));
	if (strncmp(classname, "weapon_", 7) != 0)
	{
		return;
	}
	if (IsGrenadeClassname(classname))
	{
		return;
	}

	// 被存活玩家持有的武器保留，其余（地图初始/掉落/无主）销毁
	int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
	if (owner >= 1 && owner <= MaxClients && IsClientInGame(owner) && IsPlayerAlive(owner))
	{
		return;
	}

	AcceptEntityInput(entity, "Kill");
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	// 玩家死亡后清理掉落地上的武器
	CreateTimer(DROP_CLEANUP_DELAY, Timer_DropCleanup);
}

public Action Timer_DropCleanup(Handle timer)
{
	CleanupWeapons();
	return Plugin_Stop;
}

void CleanupWeapons()
{
	char classname[64];

	for (int entity = MaxClients + 1; entity <= GetMaxEntities(); entity++)
	{
		if (!IsValidEntity(entity))
		{
			continue;
		}

		GetEntityClassname(entity, classname, sizeof(classname));
		if (strncmp(classname, "weapon_", 7) != 0)
		{
			continue;
		}
		if (IsGrenadeClassname(classname))
		{
			continue;
		}

		// 仍被存活玩家持有的武器保留，其余一律销毁
		int owner = GetEntPropEnt(entity, Prop_Send, "m_hOwnerEntity");
		if (owner >= 1 && owner <= MaxClients && IsClientInGame(owner) && IsPlayerAlive(owner))
		{
			continue;
		}

		AcceptEntityInput(entity, "Kill");
	}
}

bool IsGrenadeClassname(const char[] classname)
{
	return StrEqual(classname, "weapon_hegrenade")
		|| StrEqual(classname, "weapon_flashbang")
		|| StrEqual(classname, "weapon_smokegrenade");
}
