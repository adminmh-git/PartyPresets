-- PartyPresets - window: profile list, editor, name autocomplete

local ADDON, PP = ...
local Skin = PP.Skin -- Skin.lua: EllesmereUI look when EUI is there, Blizzard look otherwise

local W, H = 580, 440
local ROW_H = 20
local MAX_SUGGEST = 8
local FOOTER_H = 44 -- EUI footer strip behind the bottom buttons

local frame          -- main window
local selected       -- profile being edited
local widgets = {}

-- ---------------------------------------------------------------- small builders

local DIALOG_BACKDROP = {
  bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
  edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32,
  insets = { left = 11, right = 12, top = 12, bottom = 11 },
}
local TOOLTIP_BACKDROP = {
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 16,
  insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

-- look: "Header" (accent colour), "Label" (default) or "Hint" (grey), see Skin.lua
local function Label(parent, text, x, y, template, look)
  local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontNormal")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetText(text)
  Skin.Apply(look or "Label", fs)
  return fs
end

local function Button(parent, text, w, h)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(w, h or 22)
  b:SetText(text)
  Skin.Apply("Button", b)
  return b
end

-- Skinned by the caller once it is anchored (EUI's input padding needs the anchor).
local function EditBox(parent, w)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(w, 20)
  e:SetAutoFocus(false)
  e:SetMaxLetters(48)
  return e
end

-- A Blizzard dropdown (the same one other Forever addons use); a cycling button if it is missing.
local function Dropdown(parent, w, getOptions, getValue, setValue)
  local ok, dd = pcall(CreateFrame, "DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
  if ok and dd and dd.SetupMenu then
    dd:SetWidth(w)
    dd:SetupMenu(function(_, root)
      for _, o in ipairs(getOptions()) do
        root:CreateRadio(o.text, function() return getValue() == o.value end, function() setValue(o.value) end, o.value)
      end
    end)
    dd.Refresh = function(self) pcall(self.GenerateMenu, self) end
    Skin.Apply("Dropdown", dd)
    return dd
  end
  local b = Button(parent, "", w)
  b.Refresh = function(self)
    local v = getValue()
    for _, o in ipairs(getOptions()) do if o.value == v then self:SetText(o.text) end end
  end
  b:SetScript("OnClick", function(self)
    local opts, v, idx = getOptions(), getValue(), 0
    for i, o in ipairs(opts) do if o.value == v then idx = i end end
    if #opts == 0 then return end
    setValue(opts[idx % #opts + 1].value)
    self:Refresh()
  end)
  return b
end

-- Simple scrolling list of pooled row buttons, on a dark holder panel (3px around the rows).
local function List(parent, x, y, w, rows, makeRow)
  local holder = CreateFrame("Frame", nil, parent)
  holder:SetPoint("TOPLEFT", x - 3, y + 3)
  holder:SetSize(w + 6, rows * ROW_H + 6)
  local bg = holder:CreateTexture(nil, "BACKGROUND")
  bg:SetColorTexture(0, 0, 0, 0.35)
  bg:SetAllPoints()
  Skin.Apply("Panel", holder, { inset = true })
  local sf = CreateFrame("ScrollFrame", nil, holder, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 3, -3)
  sf:SetSize(w, rows * ROW_H)
  Skin.Apply("ScrollBar", sf.ScrollBar)
  local child = CreateFrame("Frame", nil, sf)
  child:SetSize(w, rows * ROW_H)
  sf:SetScrollChild(child)
  local list = { holder = holder, sf = sf, child = child, rows = {}, w = w }
  function list:Row(i)
    local r = self.rows[i]
    if not r then
      r = makeRow(child, w)
      r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
      self.rows[i] = r
    end
    return r
  end
  function list:Finish(n)
    for i = n + 1, #self.rows do self.rows[i]:Hide() end
    child:SetHeight(math.max(n, 1) * ROW_H)
  end
  return list
end

-- ---------------------------------------------------------------- name sources (autocomplete)

local TOKEN_BY_LOCAL = {}
for _, t in ipairs({ LOCALIZED_CLASS_NAMES_MALE or {}, LOCALIZED_CLASS_NAMES_FEMALE or {} }) do
  for token, loc in pairs(t) do TOKEN_BY_LOCAL[loc] = token end
end

local function ColorName(name, token)
  local c = token and RAID_CLASS_COLORS and RAID_CLASS_COLORS[token]
  if c then
    local hex = c.colorStr or string.format("ff%02x%02x%02x", c.r * 255, c.g * 255, c.b * 255)
    return "|c" .. hex .. name .. "|r"
  end
  return name
end

local lastRosterRequest = 0
local function RequestRosters()
  if GetTime() - lastRosterRequest < 15 then return end
  lastRosterRequest = GetTime()
  if IsInGuild() then
    local fn = (C_GuildInfo and C_GuildInfo.GuildRoster) or GuildRoster
    if fn then pcall(fn) end
  end
  if C_FriendList and C_FriendList.ShowFriends then pcall(C_FriendList.ShowFriends) end
end

local cache, cacheTime = nil, 0
local function Candidates()
  if cache and GetTime() - cacheTime < 5 then return cache end
  local list, seen = {}, {}
  local me = (PP.PlayerName() or ""):lower()
  local function add(name, src, token, online)
    name = PP.NormName(name)
    if not name then return end
    local k = name:lower()
    if k == me then return end
    local e = seen[k]
    if e then
      e.online = e.online or online
      e.token = e.token or token
      if not e.srcs[src] then e.srcs[src] = true; e.src = e.src .. ", " .. src end
      return
    end
    e = { name = name, src = src, srcs = { [src] = true }, token = token, online = online and true or false }
    seen[k] = e
    list[#list + 1] = e
  end

  local n = GetNumGroupMembers() or 0
  local raid = IsInRaid()
  for i = 1, n do
    local unit = raid and ("raid" .. i) or ("party" .. i)
    if UnitExists(unit) and not UnitIsUnit(unit, "player") then
      local _, token = UnitClass(unit)
      add(GetUnitName(unit, true) or UnitName(unit), "Group", token, true)
    end
  end

  if C_FriendList and C_FriendList.GetNumFriends then
    for i = 1, C_FriendList.GetNumFriends() or 0 do
      local info = C_FriendList.GetFriendInfoByIndex(i)
      if info and info.name then add(info.name, "Friend", TOKEN_BY_LOCAL[info.className or ""], info.connected) end
    end
  end

  if BNGetNumFriends and C_BattleNet and C_BattleNet.GetFriendAccountInfo then
    for i = 1, (BNGetNumFriends()) or 0 do
      local ok, info = pcall(C_BattleNet.GetFriendAccountInfo, i)
      local gi = ok and info and info.gameAccountInfo
      if gi and gi.clientProgram == BNET_CLIENT_WOW and gi.characterName and gi.characterName ~= ""
          and (not gi.wowProjectID or not WOW_PROJECT_ID or gi.wowProjectID == WOW_PROJECT_ID) then
        add(gi.characterName, "BNet", gi.className and TOKEN_BY_LOCAL[gi.className], gi.isOnline)
      end
    end
  end

  if IsInGuild() and GetNumGuildMembers then
    for i = 1, (GetNumGuildMembers()) or 0 do
      local name, _, _, _, _, _, _, _, online, _, token = GetGuildRosterInfo(i)
      if name then add(name, "Guild", token, online) end
    end
  end

  for _, p in ipairs(PP.Profiles()) do
    for _, m in ipairs(p.members) do add(m, "Profile") end
  end

  cache, cacheTime = list, GetTime()
  return list
end

local function Matches(text)
  local q = (text or ""):lower():gsub("^%s+", "")
  if q == "" then return {} end
  local inProfile = {}
  if selected then for _, m in ipairs(selected.members) do inProfile[m:lower()] = true end end
  local out = {}
  for _, e in ipairs(Candidates()) do
    local k = e.name:lower()
    if not inProfile[k] then
      local score
      if k:sub(1, #q) == q then score = 1
      elseif k:find(" " .. q, 1, true) then score = 2   -- surname / second word
      elseif k:find(q, 1, true) then score = 3 end
      if score then out[#out + 1] = { e = e, score = score } end
    end
  end
  table.sort(out, function(a, b)
    if a.score ~= b.score then return a.score < b.score end
    if a.e.online ~= b.e.online then return a.e.online end
    return a.e.name < b.e.name
  end)
  local res = {}
  for i = 1, math.min(#out, MAX_SUGGEST) do res[i] = out[i].e end
  return res
end

-- ---------------------------------------------------------------- refresh

local Refresh -- forward

local function SelectProfile(p)
  selected = p
  Refresh()
end

local function RefreshProfiles()
  local list = widgets.profileList
  local ps = PP.Profiles()
  for i, p in ipairs(ps) do
    local r = list:Row(i)
    r.profile = p
    r.text:SetText(p.name)
    if p == selected then
      r.sel:Show()
      -- EUI: selected name in the accent colour (Blizzard look: stays white)
      if Skin.IsEUI() then r.text:SetTextColor(Skin.Accent()) else r.text:SetTextColor(1, 1, 1) end
    else
      r.sel:Hide()
      r.text:SetTextColor(1, 1, 1)
    end
    r:Show()
  end
  list:Finish(#ps)
end

local function RefreshMembers()
  local list = widgets.memberList
  local members = selected and selected.members or {}
  local tokens = {}
  for _, e in ipairs(Candidates()) do tokens[e.name:lower()] = e end
  for i, m in ipairs(members) do
    local r = list:Row(i)
    r.index = i
    local e = tokens[m:lower()]
    local txt = ColorName(m, e and e.token)
    if e and e.online then txt = txt .. "  |cff20ff20online|r" end
    r.text:SetText(txt)
    r:Show()
  end
  list:Finish(#members)
  widgets.emptyHint:SetShown(selected ~= nil and #members == 0)
end

function Refresh()
  if not frame then return end
  local ps = PP.Profiles()
  if selected then
    local still = false
    for _, p in ipairs(ps) do if p == selected then still = true end end
    if not still then selected = nil end
  end
  selected = selected or ps[1]
  RefreshProfiles()

  local has = selected ~= nil
  for _, wdg in ipairs(widgets.editorOnly) do wdg:SetShown(has) end
  if not has then return end

  if not widgets.nameBox:HasFocus() then widgets.nameBox:SetText(selected.name) end
  widgets.lootDD:Refresh()
  widgets.threshDD:Refresh()
  local master = selected.loot == 2
  widgets.masterLabel:SetShown(master)
  widgets.masterDD:SetShown(master)
  if master then widgets.masterDD:Refresh() end
  local rolls = selected.loot ~= 0
  widgets.threshLabel:SetShown(rolls)
  widgets.threshDD:SetShown(rolls)
  RefreshMembers()
  widgets.runBtn:SetText("Run \"" .. selected.name .. "\"")
end

-- ---------------------------------------------------------------- autocomplete popup

local popup

local function HidePopup() if popup then popup:Hide() end end

local function AddFromBox(name)
  if not selected then return end
  local box = widgets.addBox
  local ok, res = PP.AddMember(selected, name or box:GetText())
  if ok then
    box:SetText("")
    HidePopup()
    Refresh()
  else
    PP.Print(res)
  end
end

local function ShowSuggestions()
  local box = widgets.addBox
  local res = Matches(box:GetText())
  popup.items = res
  popup.sel = (#res > 0) and 1 or 0
  if #res == 0 then popup:Hide(); return end
  for i = 1, MAX_SUGGEST do
    local r = popup.rows[i]
    local e = res[i]
    if e then
      r.name = e.name
      r.left:SetText(ColorName(e.name, e.token) .. (e.online and " |cff20ff20*|r" or ""))
      r.right:SetText("|cff999999" .. e.src .. "|r")
      r.sel:SetShown(i == popup.sel)
      r:Show()
    else
      r:Hide()
    end
  end
  popup:SetHeight(#res * 18 + 10)
  popup:Show()
end

local function MoveSelection(d)
  if not popup:IsShown() or #popup.items == 0 then return end
  popup.sel = ((popup.sel - 1 + d) % #popup.items) + 1
  for i = 1, MAX_SUGGEST do popup.rows[i].sel:SetShown(i == popup.sel) end
end

local function BuildPopup(anchor)
  popup = CreateFrame("Frame", nil, frame, "BackdropTemplate")
  popup:SetBackdrop(TOOLTIP_BACKDROP)
  popup:SetBackdropColor(0, 0, 0, 0.95)
  popup:SetFrameStrata("TOOLTIP")
  popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -6, -2)
  popup:SetWidth(280)
  Skin.Apply("Panel", popup)
  popup.rows, popup.items, popup.sel = {}, {}, 0
  for i = 1, MAX_SUGGEST do
    local r = CreateFrame("Button", nil, popup)
    r:SetSize(270, 18)
    r:SetPoint("TOPLEFT", 5, -5 - (i - 1) * 18)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    Skin.Apply("Highlight", r)
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints()
    r.sel:SetColorTexture(1, 0.82, 0, 0.25)
    Skin.Apply("Selection", r.sel)
    r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.left:SetPoint("LEFT", 4, 0)
    Skin.Apply("Font", r.left)
    r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.right:SetPoint("RIGHT", -4, 0)
    Skin.Apply("Font", r.right)
    r:SetScript("OnClick", function(self) AddFromBox(self.name) end)
    popup.rows[i] = r
  end
  popup:Hide()
end

-- ---------------------------------------------------------------- window

local function Build()
  frame = CreateFrame("Frame", "PartyPresetsFrame", UIParent, "BackdropTemplate")
  frame:SetSize(W, H)
  frame:SetBackdrop(DIALOG_BACKDROP)
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  frame:SetScript("OnDragStart", frame.StartMoving)
  frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local p, _, rp, x, y = self:GetPoint()
    PartyPresetsDB.point = { p, rp, x, y }
  end)
  local pt = PartyPresetsDB.point
  if pt then frame:SetPoint(pt[1], UIParent, pt[2], pt[3], pt[4]) else frame:SetPoint("CENTER") end
  frame:Hide()
  tinsert(UISpecialFrames, "PartyPresetsFrame") -- Escape closes it
  frame:SetScript("OnShow", function() RequestRosters(); cache = nil; Refresh() end)
  frame:SetScript("OnHide", HidePopup)

  local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOP", 0, -18)
  title:SetText("PartyPresets")
  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -6, -6)
  -- EUI look: themed backdrop, title + close in its title strip, a footer strip behind the buttons
  frame.TitleText, frame.CloseButton = title, close
  local eui = Skin.IsEUI()
  local footY = eui and (FOOTER_H - 24) / 2 or 18
  Skin.Apply("Shell", frame, eui and { bottomBar = FOOTER_H } or nil)

  -- left: profiles
  Label(frame, "Profiles", 22, -46, nil, "Header")
  widgets.profileList = List(frame, 24, -66, 150, 14, function(parent, w)
    local r = CreateFrame("Button", nil, parent)
    r:SetSize(w, ROW_H)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    Skin.Apply("Highlight", r)
    r.sel = r:CreateTexture(nil, "BACKGROUND")
    r.sel:SetAllPoints()
    r.sel:SetColorTexture(1, 0.82, 0, 0.3)
    Skin.Apply("Selection", r.sel)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.text:SetPoint("LEFT", 6, 0)
    r.text:SetPoint("RIGHT", -4, 0)
    r.text:SetJustifyH("LEFT")
    Skin.Apply("Font", r.text)
    r:SetScript("OnClick", function(self) SelectProfile(self.profile) end)
    return r
  end)

  local newBtn = Button(frame, "New", 82, 24)
  newBtn:SetPoint("BOTTOMLEFT", 20, footY)
  newBtn:SetScript("OnClick", function()
    local p = PP.NewProfile("New Profile")
    SelectProfile(p)
    widgets.nameBox:SetFocus()
    widgets.nameBox:HighlightText()
  end)
  local delBtn = Button(frame, "Delete", 82, 24)
  delBtn:SetPoint("LEFT", newBtn, "RIGHT", 4, 0)
  delBtn:SetScript("OnClick", function()
    if selected then StaticPopup_Show("PARTYPRESETS_DELETE", selected.name, nil, selected) end
  end)

  -- right: editor
  local X = 214
  local editorOnly = {}
  local function E(w) editorOnly[#editorOnly + 1] = w; return w end

  E(Label(frame, "Name", X, -50))
  local nameBox = E(EditBox(frame, 220))
  nameBox:SetPoint("TOPLEFT", X + 86, -46)
  Skin.Apply("EditBox", nameBox)
  local function commitName(self)
    if not selected then return end
    local ok, err = PP.RenameProfile(selected, self:GetText())
    if not ok then PP.Print(err); self:SetText(selected.name) end
    Refresh()
  end
  nameBox:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  nameBox:SetScript("OnEscapePressed", function(self) self:SetText(selected and selected.name or ""); self:ClearFocus() end)
  nameBox:SetScript("OnEditFocusLost", commitName)
  widgets.nameBox = nameBox

  E(Label(frame, "Loot", X, -84))
  widgets.lootDD = E(Dropdown(frame, 200, function() return PP.LOOT end,
    function() return selected and selected.loot end,
    function(v) if selected then selected.loot = v; Refresh() end end))
  widgets.lootDD:SetPoint("TOPLEFT", X + 80, -78)

  widgets.threshLabel = E(Label(frame, "Threshold", X, -116))
  widgets.threshDD = E(Dropdown(frame, 200, function() return PP.THRESHOLD end,
    function() return selected and selected.threshold end,
    function(v) if selected then selected.threshold = v; Refresh() end end))
  widgets.threshDD:SetPoint("TOPLEFT", X + 80, -110)

  widgets.masterLabel = E(Label(frame, "Looter", X, -148))
  widgets.masterDD = E(Dropdown(frame, 200, function()
      local opts = { { value = "", text = "Me" } }
      if selected then for _, m in ipairs(selected.members) do opts[#opts + 1] = { value = m, text = m } end end
      return opts
    end,
    function() return selected and selected.master or "" end,
    function(v) if selected then selected.master = v; Refresh() end end))
  widgets.masterDD:SetPoint("TOPLEFT", X + 80, -142)

  E(Label(frame, "Members", X, -180, nil, "Header"))
  widgets.memberList = List(frame, X + 2, -200, 320, 6, function(parent, w)
    local r = CreateFrame("Frame", nil, parent)
    r:SetSize(w, ROW_H)
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    r.text:SetPoint("LEFT", 6, 0)
    Skin.Apply("Font", r.text)
    local x = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
    x:SetSize(24, 18)
    x:SetText("x")
    x:SetPoint("RIGHT", -2, 0)
    Skin.Apply("RemoveX", x)
    x:SetScript("OnClick", function()
      if selected then PP.RemoveMember(selected, r.index); Refresh() end
    end)
    x:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText("Remove from this profile")
      GameTooltip:Show()
    end)
    x:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return r
  end)
  editorOnly[#editorOnly + 1] = widgets.memberList.holder
  widgets.emptyHint = E(Label(frame, "Nobody yet: type a name below or use \"Current group\".", X + 8, -206, "GameFontDisableSmall", "Hint"))

  local addBox = E(EditBox(frame, 180))
  addBox:SetPoint("TOPLEFT", X + 6, -332)
  Skin.Apply("EditBox", addBox)
  widgets.addBox = addBox
  local addBtn = E(Button(frame, "Add", 56))
  addBtn:SetPoint("LEFT", addBox, "RIGHT", 6, 0)
  addBtn:SetScript("OnClick", function() AddFromBox() end)
  local grpBtn = E(Button(frame, "Current group", 110))
  grpBtn:SetPoint("LEFT", addBtn, "RIGHT", 4, 0)
  grpBtn:SetScript("OnClick", function()
    if not selected then return end
    local added = {}
    for _, m in ipairs(PP.GroupMembers()) do
      local ok, nm = PP.AddMember(selected, m)
      if ok then added[#added + 1] = nm end
    end
    PP.Print(#added > 0 and ("Added " .. table.concat(added, ", ") .. ".") or "Nobody new in your group.")
    Refresh()
  end)
  E(Label(frame, "Suggestions: friends, guild, Battle.net, group.", X + 4, -358, "GameFontDisableSmall", "Hint"))

  BuildPopup(addBox)
  addBox:SetScript("OnTextChanged", function(self, user) if user then ShowSuggestions() end end)
  addBox:SetScript("OnEnterPressed", function(self)
    if popup:IsShown() and popup.sel > 0 and popup.items[popup.sel] then
      AddFromBox(popup.items[popup.sel].name)
    else
      AddFromBox()
    end
  end)
  addBox:SetScript("OnTabPressed", function(self)
    if popup:IsShown() and popup.sel > 0 and popup.items[popup.sel] then
      self:SetText(popup.items[popup.sel].name)
      self:SetCursorPosition(#self:GetText())
      HidePopup()
    end
  end)
  addBox:SetScript("OnArrowPressed", function(_, k)
    if k == "UP" then MoveSelection(-1) elseif k == "DOWN" then MoveSelection(1) end
  end)
  addBox:SetScript("OnEscapePressed", function(self)
    if popup:IsShown() then HidePopup() else self:ClearFocus() end
  end)
  addBox:SetScript("OnEditFocusLost", function()
    -- a click on a suggestion lands after the focus is gone
    C_Timer.After(0.2, function() if not addBox:HasFocus() then HidePopup() end end)
  end)

  local runBtn = E(Button(frame, "Run", 170, 24))
  runBtn:SetPoint("BOTTOMLEFT", X, footY)
  runBtn:SetScript("OnClick", function() if selected then PP.Run(selected) end end)
  widgets.runBtn = runBtn
  local barBtn = E(Button(frame, "Put on action bar", 150, 24))
  barBtn:SetPoint("LEFT", runBtn, "RIGHT", 6, 0)
  barBtn:SetScript("OnClick", function() if selected then PP.PickupMacro(selected) end end)
  barBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:SetText("Put on action bar")
    GameTooltip:AddLine("Creates the macro for this profile and puts it on your cursor.", 1, 1, 1, true)
    GameTooltip:AddLine("Drop it on any action bar slot.", 1, 1, 1, true)
    GameTooltip:AddLine("Shift-click the bar button to open this window.", 0.7, 0.7, 0.7, true)
    GameTooltip:Show()
  end)
  barBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

  widgets.editorOnly = editorOnly

  -- refresh online markers / class colours when rosters arrive
  frame:RegisterEvent("GUILD_ROSTER_UPDATE")
  frame:RegisterEvent("FRIENDLIST_UPDATE")
  frame:RegisterEvent("GROUP_ROSTER_UPDATE")
  frame:SetScript("OnEvent", function()
    cache = nil
    if frame:IsShown() then RefreshMembers() end
  end)
end

-- EUI accent colour changed live: recolour the selected profile name.
Skin.OnLooksChanged(function() if frame and frame:IsShown() then Refresh() end end)

StaticPopupDialogs["PARTYPRESETS_DELETE"] = {
  text = "Delete the profile \"%s\"?\n(Its action bar macro is deleted too.)",
  button1 = YES or "Yes",
  button2 = NO or "No",
  OnAccept = function(_, p) PP.DeleteProfile(p); selected = nil; Refresh() end,
  timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

function PP.ShowUI(p)
  if not frame then Build() end
  if p then selected = p end
  frame:Show()
  Refresh()
end

function PP.ToggleUI()
  if frame and frame:IsShown() then frame:Hide() else PP.ShowUI() end
end
