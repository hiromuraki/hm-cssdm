/**
 * hm_spawn_armor.sp
 * 出生护甲：0=无，1=护甲，2=护甲+头盔（独立插件）
 */

#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#if !defined PLUGIN_VERSION
#define PLUGIN_VERSION "dev"
#endif

ConVar g_cvarSpawnArmor;     // 出生护甲：0=无，1=护甲，2=头盔+护甲

public Plugin myinfo =
{
	name = "HM Spawn Armor",
	author = "HiroMuraki / DeepSeek",
	description = "出生时给予护甲（0=无，1=护甲，2=护甲+头盔）",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	HookEvent("player_spawn", Event_PlayerSpawn);

	g_cvarSpawnArmor = CreateConVar("sm_dm_spawn_armor", "1", "出生时给予护甲：0=无，1=护甲，2=护甲+头盔", FCVAR_NOTIFY, true, 0.0, true, 2.0);

	AutoExecConfig(true, "hm_spawn_armor");
}

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client == 0 || !IsClientInGame(client))
	{
		return;
	}

	GiveSpawnArmor(client);
}

void GiveSpawnArmor(int client)
{
	int armorMode = GetConVarInt(g_cvarSpawnArmor);

	if (armorMode == 1)
	{
		// 护甲
		GivePlayerItem(client, "item_kevlar");
	}
	else if (armorMode == 2)
	{
		// 护甲 + 头盔
		GivePlayerItem(client, "item_assaultsuit");
	}
	else
	{
		// 0 = 无护甲，显式清零（重生可能保留旧护甲）
		SetEntProp(client, Prop_Send, "m_ArmorValue", 0);
		SetEntProp(client, Prop_Send, "m_bHasHelmet", 0);
	}
}
