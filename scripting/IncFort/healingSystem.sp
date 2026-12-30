public Action TF2_OnTakeHealthGetMultiplier(int client, float &flMultiplier){
	float amt = GetPlayerHealingMultiplier(client);
	if(amt != 1.0){
		flMultiplier = amt;
		return Plugin_Changed;
	}
	return Plugin_Continue;
}

float GetPlayerHealingMultiplier(client){
	float debuffMagnitude = 1.0;
	float buffMagnitude = 0.0;
	float now = GetGameTime();

	if(TF2_IsPlayerInCondition(client, TFCond_Bleeding)){
		if(g_ClientCache[client].inverter == 1.0){
			buffMagnitude += 1.0;
		}
		else{
			int inflictor = TF2Util_GetPlayerConditionProvider(client, TFCond_Bleeding);
			if(IsValidClient3(inflictor)){
				if(g_ClientCache[client].knockout == 2.0)
					debuffMagnitude /= 1+5*TF2Attrib_HookValueFloat(1.0, "debuff_magnitude_mult", inflictor);
				else
					debuffMagnitude /= 1+1*TF2Attrib_HookValueFloat(1.0, "debuff_magnitude_mult", inflictor);
			}
			else{
				debuffMagnitude *= 0.5;
			}
		}
	}

	bool isMegaHeal = TF2_IsPlayerInCondition(client, TFCond_MegaHeal);
	float megaHealMult = 1.0;
	int maxHealth = TF2Util_GetEntityMaxHealth(client);
	int health = GetClientHealth(client);
	bool missingHealth = (maxHealth > health);
	int healers = GetEntProp(client, Prop_Send, "m_nNumHealers");
	if(healers > 0 && (isMegaHeal || missingHealth)){
		for(int i = 0; i < healers; ++i){
			int healer = TF2Util_GetPlayerHealer(client, i);
			if(!IsValidClient3(healer))
				continue;

			int healingWeapon = GetEntPropEnt(healer, Prop_Send, "m_hActiveWeapon");
			if(!IsValidWeapon(healingWeapon))
				continue;

			if(isMegaHeal)
				megaHealMult += GetAttribute(healingWeapon, "ubercharge effectiveness", 1.0) - 1.0;

			if(missingHealth){
				float bonusPerHealthMissing = (TF2Attrib_HookValueFloat(1.0, "low_health_heal_mult", healingWeapon) - 1.0) / maxHealth;
				buffMagnitude += bonusPerHealthMissing * (maxHealth - health);
			}
		}
	}
	if(isMegaHeal){
		int inflictor = TF2Util_GetPlayerConditionProvider(client, TFCond_MegaHeal);
		if(IsValidClient3(inflictor)){
			megaHealMult += TF2Attrib_HookValueFloat(1.0, "buff_magnitude_mult", inflictor) - 1.0;
		}
		buffMagnitude += megaHealMult;
	}
	
	if(g_ClientCache[client].regeneration == 3.0){
		buffMagnitude += 0.6;
	}
	if(g_ClientCache[client].vampire == 2.0){
		buffMagnitude += 0.25;
	}
	if(g_ClientCache[client].juggernaut == 2.0){
		buffMagnitude += 1.0;
	}
	
	// Single check for nullification + single pass over active buffs (replaces 5 loops + 12 GetGameTime calls)
	bool nullified = false;
	for(int i = 0; i < MAXBUFFS; ++i){
		if(playerBuffs[client][i].id == Buff_Nullification && playerBuffs[client][i].duration > now){
			nullified = true;
			break;
		}
	}
	bool appliedHealingBuff = false, appliedStronghold = false, appliedLeech = false, appliedDecay = false;
	for(int i = 0; i < MAXBUFFS; ++i){
		int id = playerBuffs[client][i].id;
		if(id == 0 || playerBuffs[client][i].duration < now)
			continue;

		float sev = playerBuffs[client][i].severity;
		buffMagnitude += playerBuffs[client][i].additiveIncomingHeal * sev;

		if(playerBuffs[client][i].duration <= now)
			continue;

		switch(id){
			case Buff_HealingBuff:
				if(!nullified && !appliedHealingBuff){ buffMagnitude += sev - 1.0; appliedHealingBuff = true; }
			case Buff_Stronghold:
				if(!nullified && !appliedStronghold){ buffMagnitude += 0.33 * sev; appliedStronghold = true; }
			case Buff_Leech:
				if(!appliedLeech){ debuffMagnitude /= 1.0 + sev; appliedLeech = true; }
			case Buff_Decay:
				if(!appliedDecay){ debuffMagnitude /= 1.0 + 3.0 * sev; appliedDecay = true; }
		}
	}

	if(RageBuildup[client] > 0.0 && (g_ClientCache[client].revenge == 2.0 || g_ClientCache[client].revenge == 3.0))
		buffMagnitude += RageBuildup[client]*0.5;
	
	float healingBoostPerSecond = TF2Attrib_HookValueFloat(0.0, "incoming_healing_boost_over_time", client);
	if(healingBoostPerSecond > 0.0){
		float healingBoostPerSecondCap = TF2Attrib_HookValueFloat(0.0, "incoming_healing_boost_over_time_cap", client);
		float totalBonus = healingBoostPerSecond * (now - lastDamageTime[client]);
		if(totalBonus > healingBoostPerSecondCap){
			totalBonus = healingBoostPerSecondCap;
		}
		buffMagnitude += totalBonus;
	}

	return debuffMagnitude * (1+buffMagnitude);
}
void AddPlayerHealth(client, iAdd, float flOverheal = 1.5, bool bEvent = false, healer = -1, bool allowLeech = true)
{
	if(iAdd <= 0)
		return;

	if(!bEvent && allowLeech){
		int leechIdx = FindActiveBuff(client, Buff_Leech, GetGameTime());
		if(leechIdx != -1){
			int leechInflictor = playerBuffs[client][leechIdx].inflictor;
			//You cant leech off yourself! dumb idiot infinite loop
			if(client != leechInflictor && IsValidClient3(leechInflictor)){
				AddPlayerHealth(leechInflictor, RoundToCeil(iAdd*0.5), 1.5, false, -1, false);
			}
		}
	}
	if(flOverheal > 1)
		flOverheal += TF2Attrib_HookValueFloat(1.0, "mult_patient_overheal_penalty", client)-1.0;

	int iHealth = GetClientHealth(client);
	int iMax = RoundFloat(float(TF2_GetMaxHealth(client)) * flOverheal);
	if(iHealth >= iMax)
		return;

	iAdd = RoundToCeil(iAdd * GetPlayerHealingMultiplier(client));
	int iNewHealth = iHealth + iAdd;
	if(iNewHealth > iMax)
	{
		iNewHealth = iMax;
	}
	if (iNewHealth <= iMax && iHealth != iMax)
	{
		if (bEvent)
		{
			ShowHealthGain(client, iNewHealth-iHealth, healer);
		}
		SetEntityHealth(client, iNewHealth);
	}
}
void AddBuildingHealth(building, heal, healer = -1){
	if(heal <= 0)
		return;

	int missingHealth = TF2Util_GetEntityMaxHealth(building) - GetEntProp(building, Prop_Send, "m_iHealth");
	if(missingHealth <= 0)
		return;

	if(heal > missingHealth){
		heal = missingHealth;
	}

	if(IsValidClient3(healer)){
		Handle hEvent = CreateEvent("building_healed", true);
		SetEventInt(hEvent, "building", building);
		SetEventInt(hEvent, "healer", healer);
		SetEventInt(hEvent, "amount", heal);
		FireEvent(hEvent);
	}
	AddEntHealth(building, heal);
}