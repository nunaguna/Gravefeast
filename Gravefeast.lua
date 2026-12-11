-- Gravefeast v1.04
-- Tracks corpses eaten with the Forsaken racial Cannibalize.
-- Players are tallied by name and race, NPCs by creature type and by name.
-- Every meal also goes into a full history with the victim's level and yours at the time.

local ADDON_NAME = ...
local CANNIBALIZE_ID = 20577
local CORPSE_MEMORY_SECONDS = 60   -- how long a corpse you looked at stays a candidate
local SEEN_LIMIT = 500             -- corpse GUIDs remembered so one body counts once
local RECENT_LIMIT = 25            -- meals shown by /gf recent
local HISTORY_PAGE = 50            -- meals per page on the History tab

local PREFIX = "|cff8fbc5bGravefeast|r: "
local function say(msg) DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. msg) end

-- Midnight-era clients can hand addons "secret" values in combat. Treat those as unknown.
local function safe(v)
  if v == nil then return nil end
  if issecretvalue and issecretvalue(v) then return nil end
  return v
end

local cannibalName
local function getCannibalName()
  if not cannibalName then
    if C_Spell and C_Spell.GetSpellName then
      cannibalName = C_Spell.GetSpellName(CANNIBALIZE_ID)
    elseif GetSpellInfo then
      cannibalName = GetSpellInfo(CANNIBALIZE_ID)
    end
    cannibalName = cannibalName or "Cannibalize"
  end
  return cannibalName
end

local function isCannibalize(spellID)
  spellID = safe(spellID)
  if not spellID then return false end
  if spellID == CANNIBALIZE_ID then return true end
  local name
  if C_Spell and C_Spell.GetSpellName then name = C_Spell.GetSpellName(spellID)
  elseif GetSpellInfo then name = GetSpellInfo(spellID) end
  return name ~= nil and name == getCannibalName()
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------
local char -- this character's table

local function newCharTable()
  return {
    name = "?", eaten = 0, bites = 0,
    playersEaten = 0, npcsEaten = 0, unknownEaten = 0,
    races = {}, types = {}, names = {},
    victims = {},            -- player name -> {race, class, level, faction, count, last, zone}
    history = {},            -- every meal, oldest first, never trimmed (see recordMeal)
    seen = {}, seenOrder = {},
    announce = true, showFrame = false, askNotes = true,
  }
end

-- 1.03 and earlier kept only the last 25 meals in char.recent, newest first.
-- Move them into the history, oldest first. Levels were not stored then, so
-- these entries keep their old label and are marked as migrated.
local function migrateRecent(c)
  if type(c.recent) ~= "table" then c.recent = nil return end
  local old = {}
  for i = #c.recent, 1, -1 do
    local r = c.recent[i]
    if type(r) == "table" then
      local kind = "npc"
      if r.victim then kind = "player"
      elseif r.label == "an unidentified corpse" then kind = "unknown" end
      local name = r.victim or (kind == "npc" and r.label and r.label:match("^(.-) %(")) or nil
      old[#old + 1] = {
        when = r.when, zone = r.zone, kind = kind, name = name,
        label = r.label, note = r.note, migrated = true,
      }
    end
  end
  -- Anything already in the history is newer than the old recent list.
  for _, m in ipairs(c.history) do old[#old + 1] = m end
  c.history = old
  c.recent = nil
end

local function initDB()
  GravefeastDB = GravefeastDB or {}
  GravefeastDB.chars = GravefeastDB.chars or {}
  -- WoW Forever returns an empty realm name to addons, so key by character GUID.
  local key = UnitGUID("player") or UnitName("player")
  GravefeastDB.chars[key] = GravefeastDB.chars[key] or newCharTable()
  char = GravefeastDB.chars[key]
  -- Fill in any fields added since the last version.
  for k, v in pairs(newCharTable()) do
    if char[k] == nil then char[k] = v end
  end
  if char.recent then migrateRecent(char) end
  local realm = GetRealmName and GetRealmName() or ""
  char.name = UnitName("player") .. ((realm ~= "" and ("-" .. realm)) or "")
end

local function bump(t, k) t[k] = (t[k] or 0) + 1 end

local function remember(guid)
  if not guid or char.seen[guid] then return end
  char.seen[guid] = true
  table.insert(char.seenOrder, guid)
  while #char.seenOrder > SEEN_LIMIT do
    char.seen[table.remove(char.seenOrder, 1)] = nil
  end
end

---------------------------------------------------------------------------
-- Corpse detection
---------------------------------------------------------------------------
local lastCorpse

local function snapshot(unit)
  if not UnitExists(unit) then return nil end
  if not safe(UnitIsDead(unit)) then return nil end
  local name, realm = UnitName(unit)
  name, realm = safe(name), safe(realm)
  if name and realm and realm ~= "" then name = name .. "-" .. realm end
  local info = { name = name or "Unknown", guid = safe(UnitGUID(unit)), seenAt = GetTime() }
  -- Level as the corpse shows it now. -1 means the game hides it (skull level).
  info.level = safe(UnitLevel(unit))
  if safe(UnitIsPlayer(unit)) then
    info.kind = "player"
    info.species = safe(UnitRace(unit)) or "Unknown race"
    info.class = safe(UnitClass(unit))
    info.faction = safe(UnitFactionGroup(unit))
    if GetGuildInfo then info.guild = safe((GetGuildInfo(unit))) end
  else
    info.kind = "npc"
    info.species = safe(UnitCreatureType(unit)) or "Unknown type"
    if UnitClassification then
      local cl = safe(UnitClassification(unit))
      if cl and cl ~= "normal" and cl ~= "trivial" and cl ~= "minus" then info.classif = cl end
    end
  end
  return info
end

local function watch(unit)
  local ok, info = pcall(snapshot, unit)
  if ok and info then lastCorpse = info end
end

local function findCorpse()
  for _, unit in ipairs({ "target", "mouseover", "softinteract" }) do
    local ok, info = pcall(snapshot, unit)
    if ok and info then return info end
  end
  if lastCorpse and (GetTime() - lastCorpse.seenAt) <= CORPSE_MEMORY_SECONDS then
    return lastCorpse
  end
  return nil
end

---------------------------------------------------------------------------
-- Recording a meal
---------------------------------------------------------------------------
local refreshUI -- forward declaration
local pendingToast -- name of the last new meal, shown when the channel ends

local function zoneText() return (GetRealZoneText and GetRealZoneText()) or "" end
local function subzoneText() return (GetSubZoneText and GetSubZoneText()) or "" end

local function levelText(l)
  if l == nil then return nil end
  if l == -1 then return "??" end
  return tostring(l)
end

local CLASSIF = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss" }

-- One line describing a meal, built from what was stored for it.
local function mealLabel(m)
  if m.migrated then return m.label or "?" end
  if m.kind == "unknown" then return "an unidentified corpse" end
  local lv = levelText(m.level)
  if m.kind == "player" then
    local parts = { m.race or "?" }
    if m.class then parts[1] = parts[1] .. " " .. m.class end
    if lv then parts[#parts + 1] = "lvl " .. lv end
    if m.faction then parts[#parts + 1] = m.faction end
    return (m.name or "Unknown") .. " (" .. table.concat(parts, ", ") .. ", player)"
  end
  local parts = { m.ctype or "?" }
  if lv then parts[#parts + 1] = "lvl " .. lv end
  if m.classif then parts[#parts + 1] = CLASSIF[m.classif] or m.classif end
  return (m.name or "Unknown") .. " (" .. table.concat(parts, ", ") .. ")"
end

local function lastMeal() return char.history[#char.history] end

local function recordMeal()
  char.bites = char.bites + 1
  local c = findCorpse()

  if c and c.guid and char.seen[c.guid] then
    if char.announce then say("Back for seconds on " .. c.name .. ". Corpses eaten: " .. char.eaten) end
    return
  end

  char.eaten = char.eaten + 1
  local ts = time()
  local now = date("%Y-%m-%d %H:%M:%S", ts)
  local meal = {
    ts = ts, when = now, zone = zoneText(), subzone = subzoneText(),
    myLevel = safe(UnitLevel("player")),
  }
  if not c then
    char.unknownEaten = char.unknownEaten + 1
    meal.kind = "unknown"
  elseif c.kind == "player" then
    char.playersEaten = char.playersEaten + 1
    bump(char.races, c.species)
    remember(c.guid)
    local v = char.victims[c.name] or { count = 0 }
    v.race, v.class, v.level, v.faction = c.species, c.class or v.class, c.level or v.level, c.faction or v.faction
    v.count = v.count + 1
    v.last, v.zone = now:sub(1, 16), meal.zone
    char.victims[c.name] = v
    meal.kind, meal.name, meal.race, meal.class = "player", c.name, c.species, c.class
    meal.level, meal.faction, meal.guild = c.level, c.faction, c.guild
  else
    char.npcsEaten = char.npcsEaten + 1
    bump(char.types, c.species)
    bump(char.names, c.name)
    remember(c.guid)
    meal.kind, meal.name, meal.ctype = "npc", c.name, c.species
    meal.level, meal.classif = c.level, c.classif
  end

  table.insert(char.history, meal)

  if char.announce then say("Nom. " .. mealLabel(meal) .. ". Corpses eaten: " .. char.eaten) end
  pendingToast = c and c.name or "that corpse"
  if refreshUI then refreshUI() end
end

local function addNote(text)
  text = strtrim(text or "")
  local meal = lastMeal()
  if not meal then say("Eat something first, then write the note.") return end
  if text == "" then say("Usage: /gf note it tasted like regret") return end
  meal.note = text
  if meal.kind == "player" and meal.name and char.victims[meal.name] then
    char.victims[meal.name].note = text
  end
  say("Tasting note saved for " .. mealLabel(meal) .. ".")
  if refreshUI then refreshUI() end
end

---------------------------------------------------------------------------
-- Text builders (shared by the window and chat)
---------------------------------------------------------------------------
local GOLD, WHITE, GREY = "|cffffd100", "|cffffffff", "|cff999999"

local function sorted(t, key)
  local list = {}
  for k, v in pairs(t) do list[#list + 1] = { k = k, v = v } end
  table.sort(list, function(a, b)
    local av, bv = key and a.v[key] or a.v, key and b.v[key] or b.v
    if av == bv then return a.k < b.k end
    return av > bv
  end)
  return list
end

local function tallyLines(lines, title, t, limit)
  local list = sorted(t)
  lines[#lines + 1] = GOLD .. title .. "|r"
  if #list == 0 then lines[#lines + 1] = GREY .. "   None yet|r" end
  for i = 1, math.min(limit or #list, #list) do
    lines[#lines + 1] = string.format("   %s%s|r  %d", WHITE, list[i].k, list[i].v)
  end
  lines[#lines + 1] = " "
end

local function summaryLines(c, header)
  local lines = {}
  lines[#lines + 1] = GOLD .. (header or c.name) .. "|r"
  lines[#lines + 1] = string.format("%sCorpses eaten: %d|r", WHITE, c.eaten)
  lines[#lines + 1] = string.format("   Players %d   NPCs %d   Unidentified %d", c.playersEaten, c.npcsEaten, c.unknownEaten)
  lines[#lines + 1] = string.format("   Total bites, seconds included: %d", c.bites)
  lines[#lines + 1] = " "
  tallyLines(lines, "Players by race", c.races)
  tallyLines(lines, "NPCs by creature type", c.types)
  return lines
end

local function playerLines(c)
  local lines = { GOLD .. "Players eaten (" .. c.playersEaten .. ")|r", " " }
  local list = sorted(c.victims, "count")
  if #list == 0 then lines[#lines + 1] = GREY .. "No players yet. Go find some.|r" end
  for _, e in ipairs(list) do
    local v = e.v
    lines[#lines + 1] = string.format("%s%s|r  x%d", WHITE, e.k, v.count)
    lines[#lines + 1] = string.format("   %s %s%s%s", v.race or "?", v.class or "",
      v.level and ("  lvl " .. v.level) or "", v.faction and ("  " .. v.faction) or "")
    lines[#lines + 1] = string.format("   %sLast: %s  %s|r", GREY, v.last or "?", v.zone or "")
    if v.note then lines[#lines + 1] = "   |cffc79c6eTasted: " .. v.note .. "|r" end
  end
  return lines
end

local function npcLines(c)
  local lines = {}
  tallyLines(lines, "NPCs by creature type", c.types)
  tallyLines(lines, "Most eaten NPCs", c.names)
  return lines
end

-- Meals matching an optional date prefix ("2026-12-11" or "2026-12"), newest first.
local function filteredMeals(c, datePrefix)
  local list = {}
  for i = #c.history, 1, -1 do
    local m = c.history[i]
    if not datePrefix or (m.when and m.when:sub(1, #datePrefix) == datePrefix) then
      list[#list + 1] = m
    end
  end
  return list
end

local function mealLines(lines, m)
  lines[#lines + 1] = WHITE .. mealLabel(m) .. "|r"
  local place = m.zone or ""
  if m.subzone and m.subzone ~= "" and m.subzone ~= place then place = place .. ", " .. m.subzone end
  local extra = {}
  if m.myLevel then extra[#extra + 1] = "you were " .. levelText(m.myLevel) end
  if m.guild then extra[#extra + 1] = "<" .. m.guild .. ">" end
  lines[#lines + 1] = string.format("   %s%s  %s%s|r", GREY, m.when or "?", place,
    #extra > 0 and ("  " .. table.concat(extra, "  ")) or "")
  if m.note then lines[#lines + 1] = "   |cffc79c6eTasted: " .. m.note .. "|r" end
end

local function pageCount(n) return math.max(1, math.ceil(n / HISTORY_PAGE)) end

local function historyLines(c, page, datePrefix)
  local list = filteredMeals(c, datePrefix)
  local pages = pageCount(#list)
  page = math.min(math.max(page or 1, 1), pages)
  local first = (page - 1) * HISTORY_PAGE + 1
  local last = math.min(first + HISTORY_PAGE - 1, #list)
  local title = "Meal history" .. (datePrefix and (" for " .. datePrefix) or "")
  local lines = { string.format("%s%s|r  %s(%d meals, page %d of %d)|r", GOLD, title, GREY, #list, page, pages), " " }
  if #list == 0 then lines[#lines + 1] = GREY .. "Nothing yet.|r" end
  for i = first, last do mealLines(lines, list[i]) end
  return lines, page, pages
end

local function recentLines(c)
  local list = filteredMeals(c)
  local lines = { GOLD .. "Last " .. math.min(RECENT_LIMIT, #list) .. " of " .. #list .. " meals|r", " " }
  if #list == 0 then lines[#lines + 1] = GREY .. "Nothing yet.|r" end
  for i = 1, math.min(RECENT_LIMIT, #list) do mealLines(lines, list[i]) end
  return lines
end

-- CSV for spreadsheets and PvP event scoring, oldest first.
local function csvField(v)
  if v == nil then return "" end
  v = tostring(v)
  if v:find('[",\n]') then v = '"' .. v:gsub('"', '""') .. '"' end
  return v
end

local function historyCSV(c, datePrefix)
  local out = { "date,time,kind,name,race_or_type,class,level,faction,guild,npc_rank,your_level,zone,subzone,note" }
  local list = filteredMeals(c, datePrefix)
  for i = #list, 1, -1 do
    local m = list[i]
    local d, t = (m.when or ""):match("^(%S+)%s+(%S+)$")
    local row = {
      d or m.when, t, m.kind, m.name, m.race or m.ctype, m.class,
      levelText(m.level), m.faction, m.guild, m.classif and (CLASSIF[m.classif] or m.classif),
      levelText(m.myLevel), m.zone, m.subzone, m.note,
    }
    for j = 1, 14 do row[j] = csvField(row[j]) end
    out[#out + 1] = table.concat(row, ",")
  end
  return table.concat(out, "\n"), #list
end

local function combined()
  local total = newCharTable()
  for _, c in pairs(GravefeastDB.chars) do
    for _, f in ipairs({ "eaten", "bites", "playersEaten", "npcsEaten", "unknownEaten" }) do
      total[f] = total[f] + (c[f] or 0)
    end
    for _, f in ipairs({ "races", "types", "names" }) do
      for k, v in pairs(c[f] or {}) do total[f][k] = (total[f][k] or 0) + v end
    end
  end
  local lines = summaryLines(total, "All characters combined")
  lines[#lines + 1] = GOLD .. "By character|r"
  for _, c in pairs(GravefeastDB.chars) do
    lines[#lines + 1] = string.format("   %s%s|r  %d", WHITE, c.name or "?", c.eaten or 0)
  end
  return lines
end

---------------------------------------------------------------------------
-- Main window
---------------------------------------------------------------------------
local win, currentTab
local historyPage, historyPages = 1, 1
local HISTORY_TAB = 4
local TABS = {
  { "Summary", function() return summaryLines(char) end },
  { "Players", function() return playerLines(char) end },
  { "NPCs", function() return npcLines(char) end },
  { "History", function()
      local lines
      lines, historyPage, historyPages = historyLines(char, historyPage)
      return lines
    end },
  { "All chars", combined },
}

---------------------------------------------------------------------------
-- Export window: CSV you can copy out with Ctrl+A, Ctrl+C
---------------------------------------------------------------------------
local exportWin
local function showExport(datePrefix)
  if not exportWin then
    exportWin = CreateFrame("Frame", "GravefeastExport", UIParent, "BasicFrameTemplateWithInset")
    exportWin:SetSize(520, 360)
    exportWin:SetPoint("CENTER", 0, 40)
    exportWin:SetFrameStrata("DIALOG")
    exportWin:SetMovable(true)
    exportWin:EnableMouse(true)
    exportWin:RegisterForDrag("LeftButton")
    exportWin:SetScript("OnDragStart", exportWin.StartMoving)
    exportWin:SetScript("OnDragStop", exportWin.StopMovingOrSizing)
    exportWin:SetClampedToScreen(true)
    tinsert(UISpecialFrames, "GravefeastExport")
    exportWin.title = exportWin:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    exportWin.title:SetPoint("TOP", 0, -5)
    local hint = exportWin:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", 14, -30)
    hint:SetText("Click the text, press Ctrl+A then Ctrl+C, and paste it into a spreadsheet.")
    local scroll = CreateFrame("ScrollFrame", nil, exportWin, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -48)
    scroll:SetPoint("BOTTOMRIGHT", -30, 12)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetMaxLetters(0)
    box:SetFontObject(ChatFontNormal)
    box:SetWidth(470)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); exportWin:Hide() end)
    -- Read-only: put the CSV back if someone types into it.
    box:SetScript("OnTextChanged", function(self, userInput)
      if userInput and exportWin.csv then self:SetText(exportWin.csv) end
    end)
    scroll:SetScrollChild(box)
    exportWin.box = box
  end
  local csv, n = historyCSV(char, datePrefix)
  exportWin.csv = csv
  exportWin.title:SetText("Gravefeast export: " .. n .. " meals" .. (datePrefix and (" on " .. datePrefix) or ""))
  exportWin.box:SetText(csv)
  exportWin.box:SetCursorPosition(0)
  exportWin:Show()
end

local function buildWindow()
  win = CreateFrame("Frame", "GravefeastWindow", UIParent, "BasicFrameTemplateWithInset")
  win:SetSize(380, 494)
  win:SetPoint("CENTER")
  win:SetMovable(true)
  win:EnableMouse(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", win.StartMoving)
  win:SetScript("OnDragStop", win.StopMovingOrSizing)
  win:SetClampedToScreen(true)
  win:Hide()
  tinsert(UISpecialFrames, "GravefeastWindow") -- Escape closes it

  win.title = win:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  win.title:SetPoint("TOP", 0, -5)
  win.title:SetText("Gravefeast")

  win.tabs = {}
  local x = 10
  for i, tab in ipairs(TABS) do
    local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
    b:SetSize(70, 22)
    b:SetPoint("TOPLEFT", x, -30)
    b:SetText(tab[1])
    b:SetScript("OnClick", function()
      if i == HISTORY_TAB and currentTab ~= HISTORY_TAB then historyPage = 1 end
      currentTab = i
      refreshUI()
    end)
    win.tabs[i] = b
    x = x + 72
  end

  -- Page controls for the History tab, hidden on the other tabs.
  local pager = CreateFrame("Frame", nil, win)
  pager:SetSize(356, 22)
  pager:SetPoint("TOPLEFT", 12, -56)
  local function pageButton(text, x, onClick)
    local b = CreateFrame("Button", nil, pager, "UIPanelButtonTemplate")
    b:SetSize(text == "Export" and 70 or 54, 20)
    b:SetPoint("LEFT", x, 0)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
  end
  pager.newer = pageButton("Newer", 0, function() historyPage = historyPage - 1; refreshUI() end)
  pager.older = pageButton("Older", 58, function() historyPage = historyPage + 1; refreshUI() end)
  pager.export = pageButton("Export", 280, function() showExport() end)
  pager.label = pager:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  pager.label:SetPoint("LEFT", 120, 0)
  win.pager = pager

  local scroll = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", 12, -82)
  scroll:SetPoint("BOTTOMRIGHT", -30, 72)
  local child = CreateFrame("Frame", nil, scroll)
  child:SetSize(330, 10)
  scroll:SetScrollChild(child)
  win.text = child:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  win.text:SetPoint("TOPLEFT")
  win.text:SetWidth(330)
  win.text:SetJustifyH("LEFT")
  win.text:SetSpacing(2)
  win.child, win.scroll = child, scroll

  local noteLabel = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  noteLabel:SetPoint("BOTTOMLEFT", 14, 50)
  noteLabel:SetText("How did the last one taste?")
  local note = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
  note:SetSize(230, 20)
  note:SetPoint("BOTTOMLEFT", 18, 30)
  note:SetAutoFocus(false)
  note:SetMaxLetters(120)
  local function saveNote()
    addNote(note:GetText())
    note:SetText("")
    note:ClearFocus()
  end
  note:SetScript("OnEnterPressed", saveNote)
  note:SetScript("OnEscapePressed", note.ClearFocus)
  local saveBtn = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  saveBtn:SetSize(90, 22)
  saveBtn:SetPoint("LEFT", note, "RIGHT", 8, 0)
  saveBtn:SetText("Save note")
  saveBtn:SetScript("OnClick", saveNote)

  local announce = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
  announce:SetPoint("BOTTOMLEFT", 10, 8)
  announce:SetSize(24, 24)
  announce.label = announce:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  announce.label:SetPoint("LEFT", announce, "RIGHT", 2, 0)
  announce.label:SetText("Chat messages")
  announce:SetPoint("BOTTOMLEFT", 10, 8)
  announce:SetScript("OnClick", function(self) char.announce = self:GetChecked() and true or false end)
  win.announce = announce

  local counterBox = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
  counterBox:SetPoint("BOTTOMLEFT", 125, 8)
  counterBox:SetSize(24, 24)
  counterBox.label = counterBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  counterBox.label:SetPoint("LEFT", counterBox, "RIGHT", 2, 0)
  counterBox.label:SetText("Counter")
  counterBox:SetScript("OnClick", function(self) char.showFrame = self:GetChecked() and true or false; refreshUI() end)
  win.counterBox = counterBox

  local askBox = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
  askBox:SetPoint("BOTTOMLEFT", 270, 8)
  askBox:SetSize(24, 24)
  askBox.label = askBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  askBox.label:SetPoint("LEFT", askBox, "RIGHT", 2, 0)
  askBox.label:SetText("Ask after meals")
  askBox:SetScript("OnClick", function(self) char.askNotes = self:GetChecked() and true or false end)
  win.askBox = askBox

  currentTab = 1
end

---------------------------------------------------------------------------
-- Small on-screen counter
---------------------------------------------------------------------------
local counter
local function buildCounter()
  counter = CreateFrame("Frame", "GravefeastCounter", UIParent, "BackdropTemplate")
  counter:SetSize(150, 26)
  counter:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
  counter:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  counter:SetBackdropColor(0, 0, 0, 0.7)
  counter:SetMovable(true)
  counter:EnableMouse(true)
  counter:RegisterForDrag("LeftButton")
  counter:SetScript("OnDragStart", counter.StartMoving)
  counter:SetScript("OnDragStop", counter.StopMovingOrSizing)
  counter:SetClampedToScreen(true)
  counter.text = counter:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  counter.text:SetPoint("CENTER")
  counter:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then win:SetShown(not win:IsShown()) end
  end)
  counter:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
    GameTooltip:AddLine("Gravefeast")
    GameTooltip:AddDoubleLine("Players", char.playersEaten, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("NPCs", char.npcsEaten, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddDoubleLine("Unidentified", char.unknownEaten, 1, 1, 1, 1, 1, 1)
    GameTooltip:AddLine("Drag to move. Right-click for the ledger.", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  counter:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

refreshUI = function()
  if counter then
    counter.text:SetText("Corpses eaten: " .. char.eaten)
    counter:SetShown(char.showFrame)
  end
  if win then
    for i, b in ipairs(win.tabs) do
      if i == currentTab then b:LockHighlight() else b:UnlockHighlight() end
    end
    win.text:SetText(table.concat(TABS[currentTab][2](), "\n"))
    win.child:SetHeight(win.text:GetStringHeight() + 10)
    local onHistory = currentTab == HISTORY_TAB
    win.pager:SetShown(onHistory)
    if onHistory then
      win.pager.label:SetText(string.format("Page %d of %d", historyPage, historyPages))
      win.pager.newer:SetEnabled(historyPage > 1)
      win.pager.older:SetEnabled(historyPage < historyPages)
      win.scroll:SetVerticalScroll(0)
    end
    win.announce:SetChecked(char.announce)
    win.counterBox:SetChecked(char.showFrame)
    win.askBox:SetChecked(char.askNotes)
  end
end

---------------------------------------------------------------------------
-- Tasting note prompt: appears after a meal, never grabs the keyboard
-- until you click into it, and fades on its own if you ignore it.
---------------------------------------------------------------------------
local toast, toastToken = nil, 0
local TOAST_SECONDS = 25

local function buildToast()
  toast = CreateFrame("Frame", "GravefeastToast", UIParent, "BackdropTemplate")
  toast:SetSize(300, 64)
  toast:SetPoint("TOP", UIParent, "TOP", 0, -160)
  toast:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  toast:SetBackdropColor(0, 0, 0, 0.8)
  toast:SetMovable(true)
  toast:EnableMouse(true)
  toast:RegisterForDrag("LeftButton")
  toast:SetScript("OnDragStart", toast.StartMoving)
  toast:SetScript("OnDragStop", toast.StopMovingOrSizing)
  toast:SetClampedToScreen(true)
  toast:Hide()

  toast.title = toast:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  toast.title:SetPoint("TOPLEFT", 10, -9)
  toast.title:SetPoint("RIGHT", -28, 0)
  toast.title:SetJustifyH("LEFT")

  local close = CreateFrame("Button", nil, toast, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", 2, 2)
  close:SetScript("OnClick", function() toast.box:ClearFocus(); toast:Hide() end)

  local box = CreateFrame("EditBox", nil, toast, "InputBoxTemplate")
  box:SetSize(270, 20)
  box:SetPoint("BOTTOMLEFT", 16, 10)
  box:SetAutoFocus(false)
  box:SetMaxLetters(120)
  box.hint = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  box.hint:SetPoint("LEFT", 2, 0)
  box.hint:SetText("Click to write a note, Enter to save")
  box:SetScript("OnEditFocusGained", function(self) self.hint:Hide(); toastToken = toastToken + 1 end)
  box:SetScript("OnEditFocusLost", function(self) if self:GetText() == "" then self.hint:Show() end end)
  box:SetScript("OnEnterPressed", function(self)
    local text = self:GetText()
    self:SetText("")
    self:ClearFocus()
    toast:Hide()
    if strtrim(text) ~= "" then addNote(text) end
  end)
  box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus(); toast:Hide() end)
  toast.box = box
end

local function showToast(name)
  if not toast or not char.askNotes then return end
  toast.title:SetText("How did " .. name .. " taste?")
  toast.box:SetText("")
  toast.box.hint:Show()
  toast:Show()
  toastToken = toastToken + 1
  local myToken = toastToken
  C_Timer.After(TOAST_SECONDS, function()
    if toastToken == myToken and not toast.box:HasFocus() then toast:Hide() end
  end)
end

---------------------------------------------------------------------------
-- Slash commands
---------------------------------------------------------------------------
local function toChat(lines) for _, l in ipairs(lines) do DEFAULT_CHAT_FRAME:AddMessage(l) end end

SLASH_GRAVEFEAST1 = "/gravefeast"
SLASH_GRAVEFEAST2 = "/gf"
SlashCmdList.GRAVEFEAST = function(msg)
  msg = strtrim(msg or "")
  local noteText = msg:match("^[Nn][Oo][Tt][Ee]%s+(.+)$")
  if noteText then addNote(noteText) return end
  msg = strlower(msg)
  local exportArg = msg:match("^export%s*(.*)$")
  local historyArg = msg:match("^history%s*(.*)$")
  if exportArg then
    if exportArg ~= "" and not exportArg:match("^%d%d%d%d%-%d%d") then
      say("Usage: /gf export, or /gf export 2026-12-11 for one day")
      return
    end
    showExport(exportArg ~= "" and exportArg or nil)
    return
  elseif historyArg then
    if historyArg == "" or not historyArg:match("^%d%d%d%d%-%d%d") then
      say("Usage: /gf history 2026-12-11 (prints that day's meals to chat)")
      return
    end
    local list = filteredMeals(char, historyArg)
    local lines = { GOLD .. "Meals on " .. historyArg .. ": " .. #list .. "|r" }
    for i = #list, 1, -1 do mealLines(lines, list[i]) end
    toChat(lines)
    return
  end
  if msg == "" then
    refreshUI()
    win:SetShown(not win:IsShown())
  elseif msg == "chat" then
    toChat(summaryLines(char))
  elseif msg == "players" then
    toChat(playerLines(char))
  elseif msg == "all" then
    toChat(combined())
  elseif msg == "recent" then
    toChat(recentLines(char))
  elseif msg == "show" then
    char.showFrame = not char.showFrame
    refreshUI()
  elseif msg == "ask" then
    char.askNotes = not char.askNotes
    refreshUI()
    say("Tasting note prompt " .. (char.askNotes and "on." or "off."))
  elseif msg == "quiet" then
    char.announce = not char.announce
    refreshUI()
    say("Chat announcements " .. (char.announce and "on." or "off."))
  elseif msg == "reset confirm" then
    local name, announce, showFrame, askNotes = char.name, char.announce, char.showFrame, char.askNotes
    wipe(char)
    for k, v in pairs(newCharTable()) do char[k] = v end
    char.name, char.announce, char.showFrame, char.askNotes = name, announce, showFrame, askNotes
    refreshUI()
    say("Ledger wiped for this character.")
  elseif msg == "reset" then
    say("This wipes this character's ledger. Type /gf reset confirm to do it.")
  else
    say("/gf (window), /gf note <text>, /gf ask, /gf chat, /gf players, /gf all, /gf recent, /gf history <date>, /gf export [date], /gf show, /gf quiet, /gf reset")
  end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event, ...)
  if event == "PLAYER_LOGIN" then
    initDB()
    buildWindow()
    buildCounter()
    buildToast()
    refreshUI()
    self:RegisterEvent("PLAYER_TARGET_CHANGED")
    self:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
    self:RegisterUnitEvent("UNIT_HEALTH", "target")
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    self:RegisterUnitEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
    local _, englishRace = UnitRace("player")
    if englishRace ~= "Scourge" then
      say("Loaded, though only Forsaken can Cannibalize. This character will not log meals.")
    end
  elseif event == "PLAYER_TARGET_CHANGED" or event == "UNIT_HEALTH" then
    watch("target")
  elseif event == "UPDATE_MOUSEOVER_UNIT" then
    watch("mouseover")
  elseif event == "UNIT_SPELLCAST_CHANNEL_START" then
    local _, _, spellID = ...
    if isCannibalize(spellID) then
      local ok, err = pcall(recordMeal)
      if not ok then say("Could not log that meal: " .. tostring(err)) end
    end
  elseif event == "UNIT_SPELLCAST_CHANNEL_STOP" then
    local _, _, spellID = ...
    if pendingToast and isCannibalize(spellID) then
      local name = pendingToast
      pendingToast = nil
      showToast(name)
    end
  end
end)
