#pragma semicolon 1
#pragma newdecls required

#include <sourcemod>
#include <cstrike>
#include <sdktools>

#if !defined PLUGIN_VERSION
#define PLUGIN_VERSION "dev"
#endif

#define WEAPON_COUNT 24
#define MENU_TIME MENU_TIME_FOREVER

enum WeaponCategory
{
	Cat_Assault,
	Cat_Sniper,
	Cat_SMG,
	Cat_Shotgun,
	Cat_MG,
	Cat_Pistol
}

enum struct WeaponEntry
{
	WeaponCategory cat;
	char name[32];
	char classname[64];
	int clip;
}

static const WeaponEntry g_Weapons[WEAPON_COUNT] =
{
	{ Cat_Assault, "AK-47",    "weapon_ak47",     30 },
	{ Cat_Assault, "M4A1",     "weapon_m4a1",     30 },
	{ Cat_Assault, "FAMAS",    "weapon_famas",    25 },
	{ Cat_Assault, "Galil",    "weapon_galil",    35 },
	{ Cat_Assault, "AUG",      "weapon_aug",      30 },
	{ Cat_Assault, "SG552",    "weapon_sg552",    30 },
	{ Cat_Sniper,  "AWP",      "weapon_awp",      10 },
	{ Cat_Sniper,  "Scout",    "weapon_scout",    10 },
	{ Cat_Sniper,  "SG550",    "weapon_sg550",    30 },
	{ Cat_Sniper,  "G3SG1",    "weapon_g3sg1",    20 },
	{ Cat_SMG,     "TMP",      "weapon_tmp",      30 },
	{ Cat_SMG,     "MP5 Navy", "weapon_mp5navy",  30 },
	{ Cat_SMG,     "MAC-10",   "weapon_mac10",    30 },
	{ Cat_SMG,     "UMP45",    "weapon_ump45",    25 },
	{ Cat_SMG,     "P90",      "weapon_p90",      50 },
	{ Cat_Shotgun, "M3",       "weapon_m3",        8 },
	{ Cat_Shotgun, "XM1014",   "weapon_xm1014",    7 },
	{ Cat_MG,      "M249",     "weapon_m249",    100 },
	{ Cat_Pistol,  "USP",      "weapon_usp",      12 },
	{ Cat_Pistol,  "Glock",    "weapon_glock",    20 },
	{ Cat_Pistol,  "Deagle",   "weapon_deagle",    7 },
	{ Cat_Pistol,  "P228",     "weapon_p228",     13 },
	{ Cat_Pistol,  "FiveSeven","weapon_fiveseven", 20 },
	{ Cat_Pistol,  "Elite",    "weapon_elite",    30 }
};

// 玩家武器选择状态（仅保存在内存中，断线后重置）
enum struct PlayerWeaponState
{
	char szLastPrimary[64];   // 上次使用的主武器
	char szLastSecondary[64]; // 上次使用的手枪
	bool bRandomMode;         // 随机模式：每次重生都重新随机
}

PlayerWeaponState g_WeaponState[MAXPLAYERS + 1];

public Plugin myinfo =
{
	name = "HM Weapon Menu",
	author = "HiroMuraki / DeepSeek",
	description = "CS:S 武器选择菜单（含手枪）：新武器/随机武器，复活自动装备上次选择",
	version = PLUGIN_VERSION,
	url = ""
};

public void OnPluginStart()
{
	LoadTranslations("hm_weapon_menu.phrases");

	HookEvent("player_spawn", Event_PlayerSpawn);

	// 武器菜单命令（活着时随时可打开）
	RegConsoleCmd("weapon_menu", Command_WeaponMenu);
	RegConsoleCmd("sm_weaponmenu", Command_WeaponMenu);
}

public void OnClientPutInServer(int client)
{
	ResetWeaponState(client);
}

public void OnClientDisconnect(int client)
{
	ResetWeaponState(client);
}

void ResetWeaponState(int client)
{
	g_WeaponState[client].szLastPrimary[0] = '\0';
	g_WeaponState[client].szLastSecondary[0] = '\0';
	g_WeaponState[client].bRandomMode = false;
}

// ---------- 出生自动给枪 + 提示 ----------

public void Event_PlayerSpawn(Event event, const char[] name, bool dontBroadcast)
{
	int client = GetClientOfUserId(event.GetInt("userid"));
	if (client == 0 || !IsClientInGame(client))
	{
		return;
	}

	// 随机模式：每次重生都重新随机一把
	if (g_WeaponState[client].bRandomMode)
	{
		GiveRandomWeaponNow(client, false);
		return;
	}

	// 普通模式：复活后给予上次选择的武器（有记录才给）
	bool hasWeapon = (g_WeaponState[client].szLastPrimary[0] != '\0'
		|| g_WeaponState[client].szLastSecondary[0] != '\0');
	if (hasWeapon)
	{
		GiveLastWeapons(client);
	}

	// 还没选过武器时，提示如何打开武器选单
	if (!hasWeapon)
	{
		PrintToChat(client, "%T", "WeaponMenuHint", client);
	}
}

// ---------- 菜单 ----------

public Action Command_WeaponMenu(int client, int args)
{
	if (client < 1 || client > MaxClients || !IsClientInGame(client) || IsFakeClient(client))
	{
		return Plugin_Handled;
	}

	if (!IsPlayerAlive(client))
	{
		PrintToChat(client, "%T", "WeaponMenuAliveOnly", client);
		return Plugin_Handled;
	}

	ShowMainMenu(client);
	return Plugin_Handled;
}

void ShowMainMenu(int client)
{
	Menu menu = new Menu(MainMenuHandler);
	menu.SetTitle("%T", "MainMenuTitle", client);

	char display[64];
	Format(display, sizeof(display), "%T", "NewWeapons", client);
	menu.AddItem("new", display);
	Format(display, sizeof(display), "%T", "RandomWeapons", client);
	menu.AddItem("random", display);

	menu.ExitButton = true;
	menu.Display(client, MENU_TIME);
}

public int MainMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		int client = param1;
		char info[16];
		menu.GetItem(param2, info, sizeof(info));

		if (StrEqual(info, "new"))
		{
			ShowCategoryMenu(client);
		}
		else if (StrEqual(info, "random"))
		{
			// 开启随机模式：立即随机一次，之后每次重生都重新随机
			g_WeaponState[client].bRandomMode = true;
			GiveRandomWeaponNow(client, true);
		}
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}

void ShowCategoryMenu(int client)
{
	Menu menu = new Menu(CategoryMenuHandler);
	menu.SetTitle("%T", "CategoryMenuTitle", client);

	char display[64];
	Format(display, sizeof(display), "%T", "CategoryAssault", client);
	menu.AddItem("0", display);
	Format(display, sizeof(display), "%T", "CategorySniper", client);
	menu.AddItem("1", display);
	Format(display, sizeof(display), "%T", "CategorySMG", client);
	menu.AddItem("2", display);
	Format(display, sizeof(display), "%T", "CategoryShotgun", client);
	menu.AddItem("3", display);
	Format(display, sizeof(display), "%T", "CategoryMG", client);
	menu.AddItem("4", display);
	Format(display, sizeof(display), "%T", "CategoryPistol", client);
	menu.AddItem("5", display);

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME);
}

public int CategoryMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		int client = param1;
		char info[4];
		menu.GetItem(param2, info, sizeof(info));
		ShowWeaponMenu(client, StringToInt(info));
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		ShowMainMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}

void ShowWeaponMenu(int client, int category)
{
	Menu menu = new Menu(WeaponMenuHandler);

	char phrase[32];
	GetCategoryPhrase(category, phrase, sizeof(phrase));
	menu.SetTitle("%T", phrase, client);

	for (int i = 0; i < WEAPON_COUNT; i++)
	{
		if (g_Weapons[i].cat == view_as<WeaponCategory>(category))
		{
			menu.AddItem(g_Weapons[i].classname, g_Weapons[i].name);
		}
	}

	menu.ExitBackButton = true;
	menu.Display(client, MENU_TIME);
}

public int WeaponMenuHandler(Menu menu, MenuAction action, int param1, int param2)
{
	if (action == MenuAction_Select)
	{
		int client = param1;
		char classname[64];
		menu.GetItem(param2, classname, sizeof(classname));
		SelectWeapon(client, classname);
	}
	else if (action == MenuAction_Cancel && param2 == MenuCancel_ExitBack)
	{
		ShowCategoryMenu(param1);
	}
	else if (action == MenuAction_End)
	{
		delete menu;
	}

	return 0;
}

void GetCategoryPhrase(int category, char[] buffer, int maxlen)
{
	static const char names[][] =
	{
		"CategoryAssault",
		"CategorySniper",
		"CategorySMG",
		"CategoryShotgun",
		"CategoryMG",
		"CategoryPistol"
	};

	strcopy(buffer, maxlen, names[category]);
}

// ---------- 武器选择与给枪 ----------

void SelectWeapon(int client, const char[] classname)
{
	// 手动选择武器会退出随机模式，之后复活给这把
	g_WeaponState[client].bRandomMode = false;

	int slot = GetWeaponSlot(classname);
	if (slot == 1)
	{
		strcopy(g_WeaponState[client].szLastSecondary, sizeof(g_WeaponState[].szLastSecondary), classname);
	}
	else
	{
		strcopy(g_WeaponState[client].szLastPrimary, sizeof(g_WeaponState[].szLastPrimary), classname);
	}

	GiveWeapon(client, slot, classname);

	char name[32];
	GetWeaponDisplayName(classname, name, sizeof(name));
	PrintToChat(client, "%T", "WeaponEquipped", client, name);
}

void GiveLastWeapons(int client)
{
	// 主武器 + 手枪都按上次选择装备（有记录才给）
	if (g_WeaponState[client].szLastPrimary[0] != '\0')
	{
		GiveWeapon(client, 0, g_WeaponState[client].szLastPrimary);
	}
	if (g_WeaponState[client].szLastSecondary[0] != '\0')
	{
		GiveWeapon(client, 1, g_WeaponState[client].szLastSecondary);
	}
}

void GiveRandomWeaponNow(int client, bool announce)
{
	// 主武器池与手枪池
	int primaryPool[WEAPON_COUNT];
	int secondaryPool[WEAPON_COUNT];
	int primaryCount = 0;
	int secondaryCount = 0;

	for (int i = 0; i < WEAPON_COUNT; i++)
	{
		if (g_Weapons[i].cat == Cat_Pistol)
		{
			secondaryPool[secondaryCount++] = i;
		}
		else
		{
			primaryPool[primaryCount++] = i;
		}
	}

	char primaryName[32];
	char secondaryName[32];
	primaryName[0] = '\0';
	secondaryName[0] = '\0';

	// 主武器各随机一把并记录，复活后自动装备同一套
	if (primaryCount > 0)
	{
		int idx = primaryPool[GetRandomInt(0, primaryCount - 1)];
		strcopy(g_WeaponState[client].szLastPrimary, sizeof(g_WeaponState[].szLastPrimary), g_Weapons[idx].classname);
		GiveWeapon(client, 0, g_Weapons[idx].classname);
		strcopy(primaryName, sizeof(primaryName), g_Weapons[idx].name);
	}

	if (secondaryCount > 0)
	{
		int idx = secondaryPool[GetRandomInt(0, secondaryCount - 1)];
		strcopy(g_WeaponState[client].szLastSecondary, sizeof(g_WeaponState[].szLastSecondary), g_Weapons[idx].classname);
		GiveWeapon(client, 1, g_Weapons[idx].classname);
		strcopy(secondaryName, sizeof(secondaryName), g_Weapons[idx].name);
	}

	if (announce)
	{
		PrintToChat(client, "%T", "RandomWeaponGiven", client, primaryName, secondaryName);
	}
}

void GetWeaponDisplayName(const char[] classname, char[] buffer, int maxlen)
{
	for (int i = 0; i < WEAPON_COUNT; i++)
	{
		if (StrEqual(g_Weapons[i].classname, classname))
		{
			strcopy(buffer, maxlen, g_Weapons[i].name);
			return;
		}
	}

	strcopy(buffer, maxlen, classname);
}

int GetWeaponSlot(const char[] classname)
{
	for (int i = 0; i < WEAPON_COUNT; i++)
	{
		if (StrEqual(g_Weapons[i].classname, classname))
		{
			return (g_Weapons[i].cat == Cat_Pistol) ? 1 : 0;
		}
	}

	return 0;
}

void GiveWeapon(int client, int slot, const char[] weapon)
{
	// 先销毁该槽位上的旧武器，避免新枪顶掉旧枪时产生掉落物
	int old = GetPlayerWeaponSlot(client, slot);
	if (old != -1)
	{
		RemovePlayerItem(client, old);
		AcceptEntityInput(old, "Kill");
	}

	GivePlayerItem(client, weapon);
}
