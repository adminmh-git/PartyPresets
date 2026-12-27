-- PartyPresets - look of the window.
--  * With EllesmereUI (its "Blizzard Skins+" module hands out a skinner at PLAYER_LOGIN; third-party
--    skinning is on for PartyPresets by default) every frame goes through EllesmereUI's skinning API
--    (EllesmereUI\SKINNING_API.md) and follows the user's EUI theme, accent colour and font, live.
--  * Without it the window keeps the Blizzard look it is built with.
-- UI code calls Skin.Apply("<Kind>", object, ...) once per object. Calls made before the skinner
-- arrives wait in a queue and run when it does (EUI can also switch skinning on mid-session).
-- Kinds: Shell, Panel, Button, EditBox, Dropdown, ScrollBar, CloseButton, RemoveX, Font, Header,
-- Label, Hint, Highlight, Selection.

local ADDON, PP = ...
local Skin = { queue = {}, tinted = {}, looks = {} }
PP.Skin = Skin

local WHITE = "Interface\\Buttons\\WHITE8X8"
local GOLD = { 1, 0.82, 0 }
local K = {}

local HAS_EUI = (EllesmereUI and EllesmereUI.RegisterSkin) and true or false

-- ---------------------------------------------------------------- dispatch

local reported = {}
local function Run(kind, obj, ...)
  local fn = K[kind]
  if not fn then return end
  local ok, err = pcall(fn, Skin.S, obj, ...)
  if not ok and not reported[kind] then
    reported[kind] = true
    PP.Print("look (" .. kind .. ") failed: " .. tostring(err))
  end
end

function Skin.Apply(kind, obj, ...)
  if not obj then return end
  if Skin.S then
    Run(kind, obj, ...)
  elseif HAS_EUI then
    Skin.queue[#Skin.queue + 1] = { kind, obj, select("#", ...), ... }
  end
end

local function Flush()
  local q = Skin.queue
  Skin.queue = {}
  for _, e in ipairs(q) do Run(e[1], e[2], unpack(e, 4, 3 + e[3])) end
end

function Skin.IsEUI() return Skin.S ~= nil end

-- The user's EUI accent colour; Blizzard gold without EllesmereUI.
function Skin.Accent()
  local S = Skin.S
  if S and S.GetAccentColor then
    local ok, r, g, b = pcall(S.GetAccentColor)
    if ok and r then return r, g, b end
  end
  return GOLD[1], GOLD[2], GOLD[3]
end

-- fn() runs when EUI's accent/theme changes live (and once when the skinner arrives).
function Skin.OnLooksChanged(fn) Skin.looks[#Skin.looks + 1] = fn end

local function Tint(e)
  local r, g, b = Skin.Accent()
  if e.tex then e.tex:SetColorTexture(r, g, b, e.alpha) else e.fs:SetTextColor(r, g, b) end
end

function Skin.LooksChanged()
  for _, e in ipairs(Skin.tinted) do pcall(Tint, e) end
  for _, fn in ipairs(Skin.looks) do pcall(fn) end
end

if HAS_EUI then
  EllesmereUI.RegisterSkin(ADDON, function(S)
    Skin.S = S
    if S.OnLooksChanged then S.OnLooksChanged(Skin.LooksChanged) end
    Flush()
    Skin.LooksChanged()
  end)
end

-- ---------------------------------------------------------------- EllesmereUI kinds

-- Main window. frame.TitleText / frame.CloseButton are moved into EUI's 25px title strip.
function K.Shell(S, f, opts)
  if f.SetBackdrop then f:SetBackdrop(nil) end -- EUI paints its own backdrop
  S.Shell(f, opts)
  local t = f.TitleText
  if t then
    t:ClearAllPoints()
    t:SetPoint("TOP", 0, -6)
    S.Font(t, 1, 1, 1)
  end
  local c = f.CloseButton
  if c then
    S.CloseButton(c)
    c:SetSize(24, 24)
    c:ClearAllPoints()
    c:SetPoint("TOPRIGHT", -2, 0)
  end
end

function K.Panel(S, f, opts)
  if f.SetBackdrop then f:SetBackdrop(nil) end
  S.Panel(f, opts)
end

function K.Button(S, b)
  S.Button(b)
  if S.StateButtonLabel then S.StateButtonLabel(b) end
  local fs = b.GetFontString and b:GetFontString()
  if fs then S.Font(fs) end
end

function K.EditBox(S, eb)
  S.EditBox(eb, { padInput = true }) -- call after the box is anchored
  S.Font(eb)
end

-- WowStyle1DropdownTemplate; the cycling-button fallback is skinned as a button.
function K.Dropdown(S, dd)
  if dd.SetupMenu then S.Dropdown(dd) else K.Button(S, dd) end
end

-- EUI's ScrollBar primitive handles the modern MinimalScrollBar. UIPanelScrollFrameTemplate still
-- carries the old slider (arrows + ThumbTexture), so that one gets the same house look by hand:
-- art faded, a slim white thumb strip.
local function FadeTextures(frame, keep)
  if not frame or not frame.GetRegions then return end
  for _, r in ipairs({ frame:GetRegions() }) do
    if r ~= keep and r.IsObjectType and r:IsObjectType("Texture") then r:SetAlpha(0) end
  end
end

function K.ScrollBar(S, sb)
  if sb.Track or sb.Back or sb.Forward then S.ScrollBar(sb); return end
  local thumb = sb.ThumbTexture or (sb.GetThumbTexture and sb:GetThumbTexture())
  FadeTextures(sb, thumb)
  for _, b in ipairs({ sb.ScrollUpButton, sb.ScrollDownButton }) do
    FadeTextures(b)
    for _, g in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
      local t = b and b[g] and b[g](b)
      if t then t:SetAlpha(0) end
    end
  end
  if thumb then
    thumb:SetAlpha(1)
    thumb:SetColorTexture(1, 1, 1, 0.3)
    thumb:SetWidth(4)
  end
end

function K.CloseButton(S, b) S.CloseButton(b) end

-- The small "x" next to a member: the house close glyph instead of a text button.
function K.RemoveX(S, b)
  if b.SetText then b:SetText("") end
  S.CloseButton(b)
end

function K.Font(S, fs, r, g, b) S.Font(fs, r, g, b) end
function K.Label(S, fs) S.Font(fs, 0.9, 0.9, 0.9) end
function K.Hint(S, fs) S.Font(fs, 0.55, 0.55, 0.55) end

-- Section headers in the accent colour (kept in sync with live accent changes).
function K.Header(S, fs)
  S.Font(fs)
  local e = { fs = fs }
  Skin.tinted[#Skin.tinted + 1] = e
  Tint(e)
end

-- Flat white hover instead of Blizzard's gold quest-title glow.
function K.Highlight(S, btn, alpha)
  btn:SetHighlightTexture(WHITE, "ADD")
  local h = btn:GetHighlightTexture()
  if h then
    h:SetAlpha(1)
    h:SetColorTexture(1, 1, 1, alpha or 0.07)
  end
end

-- Selected-row fill in the accent colour.
function K.Selection(S, tex, alpha)
  local e = { tex = tex, alpha = alpha or 0.22 }
  Skin.tinted[#Skin.tinted + 1] = e
  Tint(e)
end
