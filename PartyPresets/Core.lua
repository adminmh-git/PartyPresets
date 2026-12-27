-- PartyPresets - Core
-- Saved group profiles: one click invites the members and sets the loot rules.

local ADDON, PP = ...
_G.PartyPresets = PP

PP.LOOT = {
  { value = 0, text = "Free for All",      word = "freeforall" },
  { value = 1, text = "Round Robin",       word = "roundrobin" },
  { value = 2, text = "Master Looter",     word = "master" },
  { value = 3, text = "Group Loot",        word = "group" },
  { value = 4, text = "Need before Greed", word = "needbeforegreed" },
}
PP.THRESHOLD = {
  { value = 2, text = "|cff1eff00Uncommon|r" },
  { value = 3, text = "|cff0070ddRare|r" },
  { value = 4, text = "|cffa335eeEpic|r" },
}
PP.MACRO_PREFIX = "PP "
PP.MACRO_ICON = "Spell_Holy_PrayerOfFortitude"
PP.PENDING_SECONDS = 120

local LOOT_BY_VALUE, LOOT_BY_WORD = {}, {}
for _, o in ipairs(PP.LOOT) do LOOT_BY_VALUE[o.value] = o; LOOT_BY_WORD[o.word] = o end

-- ---------------------------------------------------------------- helpers

function PP.Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99PartyPresets|r: " .. tostring(msg))
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Forever has no realms: names are "Name Surname". Strip a "-Realm" suffix just in case.
function PP.NormName(name)
  if type(name) ~= "string" then return nil end
  name = name:gsub("%-.*$", "")
  name = trim(name):gsub("%s+", " ")
  if name == "" then return nil end
  return name
end

local function key(name) return name and name:lower() or nil end

function PP.LootText(v)
  local o = LOOT_BY_VALUE[v]
  return o and o.text or ("method " .. tostring(v))
end

function PP.ThresholdText(v)
  for _, o in ipairs(PP.THRESHOLD) do if o.value == v then return o.text end end
  return tostring(v)
end

-- Cuts a UTF-8 string to at most n bytes without splitting a character.
local function utf8cut(s, n)
  local out, bytes = {}, 0
  for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
    if bytes + #ch > n then break end
    bytes = bytes + #ch
    out[#out + 1] = ch
  end
  return table.concat(out)
end

function PP.PlayerName()
  return PP.NormName(UnitName("player"))
end

-- ---------------------------------------------------------------- profiles

local function db() return PartyPresetsDB end

function PP.Profiles() return db().profiles end

function PP.FindProfile(name)
  if type(name) ~= "string" then return nil end
  local t = trim(name):lower()
  for i, p in ipairs(db().profiles) do
    if p.name:lower() == t then return p, i end
  end
end

function PP.UniqueProfileName(base)
  base = base or "New Profile"
  if not PP.FindProfile(base) then return base end
  for n = 2, 999 do
    local cand = base .. " " .. n
    if not PP.FindProfile(cand) then return cand end
  end
end

function PP.NewProfile(name)
  local p = { name = PP.UniqueProfileName(name), members = {}, loot = 0, threshold = 2, master = "" }
  table.insert(db().profiles, p)
  return p
end

function PP.RenameProfile(p, newName)
  newName = newName and trim(newName) or ""
  if newName == "" then return false, "The name is empty." end
  if newName:find("\n") then return false, "No line breaks, please." end
  local other = PP.FindProfile(newName)
  if other and other ~= p then return false, "A profile with that name already exists." end
  local oldMacro = PP.MacroName(p)
  p.name = newName
  PP.UpdateMacro(p, oldMacro) -- keeps an action bar button working after a rename
  return true
end

function PP.DeleteProfile(p)
  for i, q in ipairs(db().profiles) do
    if q == p then table.remove(db().profiles, i); break end
  end
  if not InCombatLockdown() then
    local idx = GetMacroIndexByName(PP.MacroName(p))
    if idx and idx > 0 then DeleteMacro(idx) end
  end
end

function PP.AddMember(p, name)
  name = PP.NormName(name)
  if not name then return false, "Enter a character name." end
  if key(name) == key(PP.PlayerName()) then return false, "That is you." end
  for _, m in ipairs(p.members) do
    if key(m) == key(name) then return false, name .. " is already in this profile." end
  end
  table.insert(p.members, name)
  return true, name
end

function PP.RemoveMember(p, index)
  local removed = table.remove(p.members, index)
  if removed and p.master ~= "" and key(p.master) == key(removed) then p.master = "" end
end

-- Current group members (without the player), in group order.
function PP.GroupMembers()
  local list = {}
  local n = GetNumGroupMembers() or 0
  if n == 0 then return list end
  local raid = IsInRaid()
  for i = 1, n do
    local unit = raid and ("raid" .. i) or ("party" .. i)
    if UnitExists(unit) and not UnitIsUnit(unit, "player") then
      local nm = PP.NormName(GetUnitName(unit, true) or UnitName(unit))
      if nm then list[#list + 1] = nm end
    end
  end
  return list
end

-- ---------------------------------------------------------------- loot

function PP.CurrentLootMethod()
  if C_PartyInfo and C_PartyInfo.GetLootMethod then
    local ok, m = pcall(C_PartyInfo.GetLootMethod)
    if ok then
      if type(m) == "number" then return m end
      if type(m) == "string" and LOOT_BY_WORD[m] then return LOOT_BY_WORD[m].value end
    end
  end
  if GetLootMethod then
    local ok, m = pcall(GetLootMethod)
    if ok and type(m) == "string" and LOOT_BY_WORD[m] then return LOOT_BY_WORD[m].value end
    if ok and type(m) == "number" then return m end
  end
end

local function setMethod(m, master)
  if C_PartyInfo and C_PartyInfo.SetLootMethod then
    if m == 2 and master then return pcall(C_PartyInfo.SetLootMethod, m, master) end
    return pcall(C_PartyInfo.SetLootMethod, m)
  elseif SetLootMethod then
    local w = LOOT_BY_VALUE[m] and LOOT_BY_VALUE[m].word
    if m == 2 and master then return pcall(SetLootMethod, w, master) end
    return pcall(SetLootMethod, w)
  end
  return false, "no loot API on this client"
end

function PP.ApplyLoot(p)
  if not IsInGroup() then PP.Print("Loot: not in a group yet."); return end
  if not UnitIsGroupLeader("player") then
    PP.Print("Loot: only the group leader can change it.")
    return
  end
  local master = nil
  if p.loot == 2 then master = (p.master ~= "" and p.master) or PP.PlayerName() end
  local ok, err = setMethod(p.loot, master)
  if not ok then PP.Print("Loot error: " .. tostring(err)); return end
  -- The threshold only matters for methods that roll; set it once the server took the method.
  if p.loot ~= 0 and SetLootThreshold then
    C_Timer.After(1, function()
      if IsInGroup() and UnitIsGroupLeader("player") and GetLootThreshold and GetLootThreshold() ~= p.threshold then
        pcall(SetLootThreshold, p.threshold)
      end
    end)
  end
  C_Timer.After(2.5, function()
    local now = PP.CurrentLootMethod()
    local text = PP.LootText(p.loot)
    if p.loot ~= 0 then text = text .. ", threshold " .. PP.ThresholdText(p.threshold) end
    if p.loot == 2 then text = text .. ", looter " .. tostring(master) end
    if now == p.loot then
      PP.Print("Loot set: " .. text)
    else
      PP.Print("|cffff5555Loot not taken by the game|r (now " .. PP.LootText(now) .. "). Click the button again once everyone is in.")
    end
  end)
end

-- ---------------------------------------------------------------- run

PP.pending = nil

local function invite(name)
  local fn = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
  local ok, err = pcall(fn, name)
  if not ok then PP.Print("Invite error for " .. name .. ": " .. tostring(err)) end
end

local function convertToRaid()
  local fn = (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid
  if fn then pcall(fn) end
end

function PP.Run(p)
  if not p then return end
  if IsInGroup() and not UnitIsGroupLeader("player") then
    PP.Print("You are not the group leader: invites and loot may be refused.")
  end
  local me = key(PP.PlayerName())
  local present = {}
  for _, m in ipairs(PP.GroupMembers()) do present[key(m)] = true end

  local todo = {}
  for _, m in ipairs(p.members) do
    local k = key(m)
    if k ~= me and not present[k] then todo[#todo + 1] = m end
  end

  local size = math.max(GetNumGroupMembers() or 0, 1)
  local needRaid = not IsInRaid() and (size + #todo) > 5
  local free = IsInRaid() and (40 - size) or (5 - size)
  local now, later = {}, {}
  for i, m in ipairs(todo) do
    if i <= free then now[#now + 1] = m else later[#later + 1] = m end
  end
  for _, m in ipairs(now) do invite(m) end

  local grouped = IsInGroup() and (GetNumGroupMembers() or 0) > 1
  if needRaid and grouped and UnitIsGroupLeader("player") then
    -- party is already full: convert now, the roster update that follows invites the rest
    convertToRaid()
  end
  local leader = UnitIsGroupLeader("player")
  local lootNow = grouped and leader and not needRaid
  local lootLater = (not grouped) or (leader and needRaid)

  if #now > 0 then PP.Print("Inviting " .. table.concat(now, ", ") .. ".") end
  if #todo == 0 and #p.members > 0 then PP.Print("Everyone from \"" .. p.name .. "\" is already in the group.") end

  if lootNow then PP.ApplyLoot(p) end
  if grouped and not leader then PP.Print("Loot: only the group leader can change it.") end
  if lootLater or #later > 0 then
    PP.pending = {
      profile = p, expires = GetTime() + PP.PENDING_SECONDS,
      loot = lootLater, needRaid = needRaid, later = later,
    }
    if lootLater then
      PP.Print("Loot (" .. PP.LootText(p.loot) .. ") will be set as soon as the first one joins.")
    end
  else
    PP.pending = nil
  end
end

function PP.RunByName(name)
  local p = PP.FindProfile(name)
  if not p then PP.Print("No profile named \"" .. tostring(name) .. "\". /pp list shows them."); return end
  PP.Run(p)
end

local function onRoster()
  local pd = PP.pending
  if not pd then return end
  if GetTime() > pd.expires then PP.pending = nil; return end
  if not IsInGroup() or (GetNumGroupMembers() or 0) < 2 or not UnitIsGroupLeader("player") then return end
  if pd.needRaid and not IsInRaid() then
    if not pd.converting then
      pd.converting = true
      convertToRaid()
    end
    return -- the next roster update (now a raid) invites the rest
  end
  if #pd.later > 0 and IsInRaid() then
    local rest = pd.later
    pd.later = {}
    for _, m in ipairs(rest) do invite(m) end
    PP.Print("Raid formed, inviting " .. table.concat(rest, ", ") .. ".")
  end
  if pd.loot then
    pd.loot = false
    PP.ApplyLoot(pd.profile)
  end
  if not pd.loot and #pd.later == 0 then PP.pending = nil end
end

-- ---------------------------------------------------------------- action bar macro

function PP.MacroName(p)
  return utf8cut(PP.MACRO_PREFIX .. p.name, 16)
end

function PP.MacroBody(p)
  return "/pp run " .. p.name
end

local function maxAccountMacros()
  return (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS)
      or MAX_ACCOUNT_MACROS or 120
end

-- Updates an existing macro of this profile (found by oldName or its current name). Creates nothing.
function PP.UpdateMacro(p, oldName)
  if InCombatLockdown() then return end
  local idx = GetMacroIndexByName(oldName or PP.MacroName(p))
  if (not idx or idx == 0) and oldName then idx = GetMacroIndexByName(PP.MacroName(p)) end
  if not idx or idx == 0 then return end
  local _, icon = GetMacroInfo(idx)
  pcall(EditMacro, idx, PP.MacroName(p), icon or PP.MACRO_ICON, PP.MacroBody(p))
end

-- Creates (or refreshes) the profile's account macro and hands it to the cursor.
function PP.PickupMacro(p)
  if InCombatLockdown() then PP.Print("Leave combat first."); return end
  local name = PP.MacroName(p)
  local idx = GetMacroIndexByName(name)
  if idx and idx > 0 then
    PP.UpdateMacro(p)
  else
    if GetNumMacros() >= maxAccountMacros() then
      PP.Print("All account macro slots are in use. Delete one in /macro first.")
      return
    end
    local ok, err = pcall(CreateMacro, name, PP.MACRO_ICON, PP.MacroBody(p), nil)
    if not ok then PP.Print("Could not create the macro: " .. tostring(err)); return end
  end
  -- Looked up again: other addons' macro handlers run inside CreateMacro and may reorder the list.
  idx = GetMacroIndexByName(name)
  if idx and idx > 0 then
    PickupMacro(idx)
    PP.Print("Drop the button on an action bar. (Macro \"" .. name .. "\", icon can be changed in /macro.)")
  end
end

-- ---------------------------------------------------------------- slash

local function listProfiles()
  local ps = PP.Profiles()
  if #ps == 0 then PP.Print("No profiles yet. /pp opens the window."); return end
  for _, p in ipairs(ps) do
    local members = #p.members > 0 and table.concat(p.members, ", ") or "(nobody)"
    PP.Print(p.name .. ": " .. members .. " | " .. PP.LootText(p.loot))
  end
end

SLASH_PARTYPRESETS1 = "/pp"
SLASH_PARTYPRESETS2 = "/partypresets"
SlashCmdList.PARTYPRESETS = function(msg)
  msg = trim(msg or "")
  local lower = msg:lower()
  local runName = msg:match("^[Rr][Uu][Nn]%s+(.+)$")
  if runName then
    -- Shift-click on the action bar button opens the editor instead.
    if IsShiftKeyDown() and PP.ShowUI then
      PP.ShowUI(PP.FindProfile(runName))
    else
      PP.RunByName(runName)
    end
  elseif lower == "list" then
    listProfiles()
  elseif lower == "minimap" then
    if PP.MinimapButton then PP.MinimapButton:Toggle() end
  elseif lower == "help" then
    PP.Print("/pp - open the window | /pp run <profile> - invite + set loot | /pp list | /pp minimap - show/hide the minimap button")
  elseif msg == "" then
    if PP.ToggleUI then PP.ToggleUI() end
  else
    -- "/pp <profile>" also works
    if PP.FindProfile(msg) then PP.RunByName(msg) else PP.Print("Unknown command. /pp help") end
  end
end

-- ---------------------------------------------------------------- events

local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("GROUP_ROSTER_UPDATE")
ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "ADDON_LOADED" and arg1 == ADDON then
    PartyPresetsDB = PartyPresetsDB or {}
    local d = PartyPresetsDB
    d.version = d.version or 1
    if not d.profiles then
      d.profiles = {}
    end
    for _, p in ipairs(d.profiles) do
      p.members = p.members or {}
      p.loot = p.loot or 0
      p.threshold = p.threshold or 2
      p.master = p.master or ""
    end
    ev:UnregisterEvent("ADDON_LOADED")
  elseif event == "GROUP_ROSTER_UPDATE" then
    onRoster()
  end
end)
