#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <sdktools>

#if !defined PLUGIN_VERSION
#define PLUGIN_VERSION "dev"
#endif

ConVar g_cvarAmmoRefill;     // 击杀后是否回满弹药
ConVar g_cvarHealthRefill;   // 击杀后回复的生命值
ConVar g_cvarHeadshotHealth; // 爆头额外回复的生命值
ConVar g_cvarArmorRefill;    // 击杀后回复的护甲

public Plugin myinfo =
{
	name = "HM Kill Reward",
	author = "HiroMuraki / DeepSeek",
	description = "击杀奖励：回满弹药 + 回复生命值",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	LoadTranslations("hm_kill_reward.phrases");

	HookEvent("player_death", Event_PlayerDeath);

	g_cvarAmmoRefill = CreateConVar("sm_dm_ammo_refill", "1", "击杀后是否回满弹药（0=关闭，1=开启）", FCVAR_NOTIFY, true, 0.0, true, 1.0);
	g_cvarHealthRefill = CreateConVar("sm_dm_health_refill", "25", "击杀后回复的生命值（0=关闭）", FCVAR_NOTIFY, true, 0.0, true, 100.0);
	g_cvarHeadshotHealth = CreateConVar("sm_dm_headshot_health", "15", "爆头额外回复的生命值（0=关闭）", FCVAR_NOTIFY, true, 0.0, true, 100.0);
	g_cvarArmorRefill = CreateConVar("sm_dm_armor_refill", "25", "击杀后回复的护甲（0=关闭）", FCVAR_NOTIFY, true, 0.0, true, 100.0);

	AutoExecConfig(true, "hm_kill_reward");
}

public void Event_PlayerDeath(Event event, const char[] name, bool dontBroadcast)
{
	int victim = GetClientOfUserId(event.GetInt("userid"));
	if (victim == 0 || !IsClientInGame(victim))
	{
		return;
	}

	// 击杀奖励：回满弹药 + 回复生命值
	int attacker = GetClientOfUserId(event.GetInt("attacker"));
	if (attacker > 0 && attacker != victim && IsClientInGame(attacker) && IsPlayerAlive(attacker))
	{
		ApplyKillReward(attacker, event.GetBool("headshot"));
	}
}

void ApplyKillReward(int attacker, bool headshot)
{
	bool bAmmoRefill = GetConVarBool(g_cvarAmmoRefill);
	int healthAmount = GetConVarInt(g_cvarHealthRefill);
	if (headshot)
	{
		healthAmount += GetConVarInt(g_cvarHeadshotHealth);
	}

	if (bAmmoRefill)
	{
		RefillAmmo(attacker);
	}

	if (healthAmount > 0)
	{
		int newHealth = GetClientHealth(attacker) + healthAmount;
		if (newHealth > 100)
		{
			newHealth = 100;
		}
		SetEntityHealth(attacker, newHealth);
	}

	int armorAmount = GetConVarInt(g_cvarArmorRefill);
	if (armorAmount > 0)
	{
		int newArmor = GetEntProp(attacker, Prop_Send, "m_ArmorValue") + armorAmount;
		if (newArmor > 100)
		{
			newArmor = 100;
		}
		SetEntProp(attacker, Prop_Send, "m_ArmorValue", newArmor);
	}

	if (bAmmoRefill)
	{
		PrintToChat(attacker, "%T", "KillRewardAmmo", attacker);
	}
	if (healthAmount > 0)
	{
		PrintToChat(attacker, "%T", "KillRewardHealth", attacker, healthAmount);
	}
	if (armorAmount > 0)
	{
		PrintToChat(attacker, "%T", "KillRewardArmor", attacker, armorAmount);
	}
}

void RefillAmmo(int client)
{
	// 主武器槽 + 手枪槽都补满
	for (int slot = 0; slot <= 1; slot++)
	{
		int weapon = GetPlayerWeaponSlot(client, slot);
		if (weapon == -1 || !IsValidEntity(weapon))
		{
			continue;
		}

		// 弹匣补满（查武器表里的最大弹匣量）
		char classname[64];
		GetEntityClassname(weapon, classname, sizeof(classname));

		int maxClip = GetMaxClipByClassname(classname);
		if (maxClip > 0)
		{
			SetEntProp(weapon, Prop_Send, "m_iClip1", maxClip);
		}

		// 备用弹药补满（GivePlayerAmmo 会自动封顶到该弹药类型的携带上限）
		int ammoType = GetEntProp(weapon, Prop_Send, "m_iPrimaryAmmoType");
		if (ammoType > 0)
		{
			GivePlayerAmmo(client, 9999, ammoType, true);
		}
	}
}

int GetMaxClipByClassname(const char[] classname)
{
	// 精简弹匣容量表（击杀回弹用，与 hm_weapon_menu 的武器表独立）
	static const char names[24][32] =
	{
		"weapon_ak47", "weapon_m4a1", "weapon_famas", "weapon_galil",
		"weapon_aug", "weapon_sg552", "weapon_awp", "weapon_scout",
		"weapon_sg550", "weapon_g3sg1", "weapon_tmp", "weapon_mp5navy",
		"weapon_mac10", "weapon_ump45", "weapon_p90", "weapon_m3",
		"weapon_xm1014", "weapon_m249", "weapon_usp", "weapon_glock",
		"weapon_deagle", "weapon_p228", "weapon_fiveseven", "weapon_elite"
	};
	static const int clips[] =
	{
		30, 30, 25, 35, 30, 30, 10, 10,
		30, 20, 30, 30, 30, 25, 50, 8,
		7, 100, 12, 20, 7, 13, 20, 30
	};

	for (int i = 0; i < sizeof(names); i++)
	{
		if (StrEqual(names[i], classname))
		{
			return clips[i];
		}
	}

	return 0;
}
