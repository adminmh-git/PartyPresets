-- PartyPresets - minimap button: a LibDataBroker launcher shown by LibDBIcon (both embedded in Libs\).
-- EllesmereUI's minimap collects it into its addon-button bar like any other LibDBIcon button, and
-- broker displays (Titan Panel, data texts, ...) pick up the same launcher.
-- Left-click: open / close the window. Right-click: menu that runs a profile (invite + loot).
local ADDON, PP = ...
local Btn = {}
PP.MinimapButton = Btn

local NAME = "PartyPresets"
local ICON = "Interface\\Icons\\" .. PP.MACRO_ICON
local GREY = "|cff9d9d9d"

local function Libs()
  local stub = _G.LibStub
  if not stub then return nil end
  return stub("LibDataBroker-1.1", true), stub("LibDBIcon-1.0", true)
end

local function MemberText(p)
  local n = #p.members
  if n == 0 then return "nobody yet" end
  return n == 1 and "1 member" or (n .. " members")
end

function Btn.FillTooltip(tt)
  tt:AddLine("PartyPresets")
  local ps = PP.Profiles()
  if #ps == 0 then
    tt:AddLine("No profiles yet - left-click to make one.", 1, 1, 1)
  else
    for _, p in ipairs(ps) do
      tt:AddDoubleLine(p.name, GREY .. MemberText(p) .. ", " .. PP.LootText(p.loot) .. "|r", 1, 1, 1)
    end
  end
  tt:AddLine(" ")
  tt:AddLine(GREY .. "Left-click:|r open / close", 1, 1, 1)
  tt:AddLine(GREY .. "Right-click:|r invite a profile", 1, 1, 1)
  tt:AddLine(GREY .. "Drag:|r move it", 1, 1, 1)
end

function Btn.ShowMenu(owner)
  if not (MenuUtil and MenuUtil.CreateContextMenu) then
    PP.Print("/pp run <profile> invites a profile. /pp list shows them.")
    return
  end
  MenuUtil.CreateContextMenu(owner, function(_, root)
    root:CreateTitle("PartyPresets")
    local ps = PP.Profiles()
    for _, p in ipairs(ps) do
      root:CreateButton("Invite " .. p.name .. " " .. GREY .. "(" .. MemberText(p) .. ")|r", function() PP.Run(p) end)
    end
    if #ps > 0 then root:CreateDivider() end
    root:CreateButton("Open window", function() PP.ShowUI() end)
  end)
end

function Btn.OnClick(frame, button)
  if button == "RightButton" then
    Btn.ShowMenu(frame)
  else
    PP.ToggleUI()
  end
end

local function Safe(label, fn, ...)
  local ok, err = pcall(fn, ...)
  if not ok then PP.Print("minimap " .. label .. " failed: " .. tostring(err)) end
end

function Btn:Setup()
  if self.registered then return end
  local ldb, icon = Libs()
  if not ldb or not icon then return end
  PartyPresetsDB.minimap = PartyPresetsDB.minimap or {}
  self.object = ldb:GetDataObjectByName(NAME) or ldb:NewDataObject(NAME, {
    type = "launcher",
    label = "PartyPresets",
    icon = ICON,
    OnClick = function(frame, button) Safe("click", Btn.OnClick, frame, button) end,
    OnTooltipShow = function(tt) Safe("tooltip", Btn.FillTooltip, tt) end,
  })
  icon:Register(NAME, self.object, PartyPresetsDB.minimap)
  self.registered = true
end

function Btn:IsShown()
  return not (PartyPresetsDB.minimap and PartyPresetsDB.minimap.hide)
end

function Btn:Toggle()
  PartyPresetsDB.minimap = PartyPresetsDB.minimap or {}
  local show = not self:IsShown()
  PartyPresetsDB.minimap.hide = not show
  local _, icon = Libs()
  if icon and self.registered then
    if show then icon:Show(NAME) else icon:Hide(NAME) end
  end
  PP.Print("minimap button " .. (show and "|cff00ff00on|r" or "|cffff5555off|r (/pp minimap brings it back)"))
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_LOGIN")
  Safe("setup", Btn.Setup, Btn)
end)
