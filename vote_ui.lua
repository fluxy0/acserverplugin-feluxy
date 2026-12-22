-- ENJOY Vote UI fuer AssettoServer VotingPresetPlugin (CSP Online-Skript)
-- Map-Vote mit Vorschaubildern, Vote/Kick Requests fuer Spieler, Admin-Panel fuer Admins.

local VOTE_SECONDS = 90          -- wie "Voting Duration Seconds" im Panel
local BASE = 'https://raw.githubusercontent.com/fluxy0/acserverplugin-feluxy/main/'
local LOGO = BASE .. 'logo.png'

-- Steam-IDs aus admins.txt (nur fuer die Anzeige des Admin-Buttons; der Server prueft Admin-Befehle selbst)
local ADMINS = {
  ['76561197968592279'] = true, -- feluxyo
  ['76561198847227022'] = true, -- heavn
  ['76561198082210929'] = true, -- müllermilch
  ['76561198054005362'] = true, -- Moo
}

local T = 0
local vote, prevVote = nil, nil
local collecting = 0
local lastErr = nil

local isAdmin = false
pcall(function() isAdmin = ADMINS[tostring(ac.getUserSteamID())] == true end)

local function norm(s)
  local r = (s or ''):lower():gsub('[^%w]', '')
  return r
end

local function previewUrl(name)
  local key
  if name:lower():find('^stay') then
    key = norm(ac.getTrackID and ac.getTrackID() or '')
  else
    key = norm((name:gsub('%s+%-%s+%d+%s+cars?.*$', '')))
  end
  return key ~= '' and (BASE .. 'previews/' .. key .. '.jpg') or nil
end

-- ---------- Spieler ----------
local function players()
  local list = {}
  local sim = ac.getSim()
  for i = 1, sim.carsCount - 1 do           -- 0 ist man selbst
    local car = ac.getCar(i)
    if car and car.isConnected then
      local name = ac.getDriverName(i) or ('Car ' .. i)
      list[#list + 1] = { idx = i, sid = tostring(car.sessionID or i), kickArg = car.sessionID and tostring(car.sessionID) or name, name = name }
    end
  end
  table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
  return list
end

-- ---------- Admin: Presetliste ----------
local presets = {}               -- { {n=, name=} }
local pendingSwitch = nil        -- { n=, name=, at= }
local SWITCH_DELAY = 15
local presetWait = 0             -- Sekunden, in denen Antworten auf /presetlist gesammelt werden
local function refreshPresets()
  presets = {}
  presetWait = 4
  ac.sendChatMessage('/presetlist')
end

-- ---------- Chat auswerten ----------
local function addChoice(n, name)
  if not vote then return end
  n = tonumber(n)
  for _, c in ipairs(vote.choices) do if c.n == n then return end end
  name = name:gsub('^%s+', ''):gsub('%s+$', '')
  vote.choices[#vote.choices + 1] = { n = n, name = name, img = previewUrl(name) }
  table.sort(vote.choices, function(a, b) return a.n < b.n end)
end

-- gibt true zurueck, wenn die Zeile im Chat ausgeblendet werden soll
local function parseLine(line)
  local low = line:lower()

  -- Antwort auf /presetlist (nur Admin, kurz nach dem Abfragen)
  if presetWait > 0 then
    local pn, pname = line:match('^%s*%[?(%d+)%]?%s*[%-:%.%)]%s*(.+)$')
    if pn then
      presets[#presets + 1] = { n = tonumber(pn), name = pname:gsub('%s+$', '') }
      return true
    end
  end

  local n, name = line:match('/vt%s+(%d+)%s*[%-:%.%)]%s*(.+)$')
  if not n and collecting > 0 then
    n, name = line:match('^%s*(%d+)%s*[%-:%.%)]%s+(.+)$')
  end
  if n and vote then addChoice(n, name) collecting = 5 return true end

  if low:find('already ongoing') then
    local v = vote or prevVote
    if v and not v.demo and #v.choices > 0 then
      vote = v
      vote.closeAt = nil
      if T - vote.started > VOTE_SECONDS then vote.started = T - VOTE_SECONDS + 30 end
    end
    return false
  end

  if vote and (low:find('vote ended') or low:find('voting ended') or low:find('won')
      or low:find('no votes') or low:find('cancel') or low:find('next track will be')
      or low:find('next preset')) then
    vote.closeAt = low:find('cancel') and T or T + 4
    return false
  end

  if low:find('vote for next') or low:find('vote for the next') then
    vote = { choices = {}, started = T, hidden = true }   -- standardmaessig geschlossen
    collecting = 5
    return true
  end
  return false
end

local lastStart, lastRequest, lastKickReq = -100, -100, -100

local function startVote()
  if T - lastStart < 10 then return end
  lastStart = T
  ac.sendChatMessage('/presetstartvote')
end

local function requestVote()
  if T - lastRequest < 60 then
    ac.setMessage('Vote Request', 'Bitte ' .. math.ceil(60 - (T - lastRequest)) .. ' s warten')
    return
  end
  lastRequest = T
  ac.sendChatMessage('VOTE REQUEST: please start a map vote (admins: /presetstartvote)')
end

local function requestKick(p)
  if T - lastKickReq < 60 then
    ac.setMessage('Kick Request', 'Bitte ' .. math.ceil(60 - (T - lastKickReq)) .. ' s warten')
    return
  end
  lastKickReq = T
  ac.sendChatMessage('KICK REQUEST: ' .. p.name .. ' - admins please check')
end

local function onChat(message, senderCarIndex)
  local msg = tostring(message)
  local mine = senderCarIndex == 0
  if mine and msg:lower():match('^%s*!vote%s*$') then startVote() return false end
  if mine and msg:find('!vtdemo', 1, true) then
    vote = { choices = {}, started = T, demo = true, hidden = true }
    for i, n in ipairs({ 'Stay on current track.', 'LD Matsuri Nagoya Shipyard', 'Flowpoint Valley', 'DCZSandStorm',
      'kb3k__silver_spine', 'Kunitomi Circuit', 'Kalahari', 'CG SEQUOIA PARK' }) do addChoice(i - 1, n) end
    return false
  end
  if senderCarIndex ~= nil and senderCarIndex >= 0 then return false end   -- nur Server-Nachrichten auswerten
  local hide = false
  for line in msg:gmatch('[^\r\n]+') do
    if parseLine(line) then hide = true end
  end
  return hide
end

ac.onChatMessage(function(message, senderCarIndex, senderSessionID)
  local ok, res = pcall(onChat, message, senderCarIndex)
  if not ok then ac.warn('[VoteUI] chat error: ' .. tostring(res)) return false end
  return res == true
end)

function script.update(dt)
  T = T + dt
  if collecting > 0 then collecting = collecting - dt end
  if presetWait > 0 then presetWait = presetWait - dt end
  if pendingSwitch and T >= pendingSwitch.at then
    ac.sendChatMessage('/presetset ' .. pendingSwitch.n)
    pendingSwitch = nil
  end
  if vote and ((vote.closeAt and T > vote.closeAt) or T - vote.started > VOTE_SECONDS + 15) then
    prevVote = vote
    vote = nil
  end
end

-- ---------- Zeichnen ----------
local C_BG = rgbm(0.05, 0.05, 0.07, 0.92)
local C_CARD = rgbm(0.14, 0.14, 0.17, 1)
local C_HOVER = rgbm(1, 0.4, 0.75, 1)
local C_MINE = rgbm(0.3, 1, 0.6, 1)
local C_ADMIN = rgbm(1, 0.8, 0.2, 1)
local C_WARN = rgbm(1, 0.3, 0.3, 1)
local C_TEXT = rgbm(1, 1, 1, 1)
local C_DIM = rgbm(0.7, 0.7, 0.75, 1)
local C_LINE = rgbm(1, 1, 1, 0.25)

local mouse, click, wasDown = vec2(), false, false
local function inside(a, b) return mouse.x >= a.x and mouse.x <= b.x and mouse.y >= a.y and mouse.y <= b.y end
local function timeLeft() return math.max(0, math.floor(VOTE_SECONDS - (T - vote.started))) end

local function voteOpen() return vote and not vote.closeAt and #vote.choices > 0 end

local function choiceName(n)
  for _, c in ipairs(vote.choices) do if c.n == n then return c.name end end
  return tostring(n)
end

-- einfacher Knopf; gibt true bei Klick zurueck
local function button(p1, size, text, color, fontSize)
  local p2 = p1 + size
  local hov = inside(p1, p2)
  ui.drawRectFilled(p1, p2, C_CARD, 5)
  ui.drawRect(p1, p2, hov and C_HOVER or C_LINE, 5, nil, hov and 2 or 1)
  ui.dwriteDrawText(text, fontSize or 13, p1 + vec2(8, math.floor((size.y - (fontSize or 13)) / 2) - 1),
    hov and C_HOVER or (color or C_TEXT))
  return click and hov
end

-- Leiste oben: "Click to vote"
local function drawMini()
  local W = ac.getSim().windowWidth
  local text = 'MAP VOTE  ' .. timeLeft() .. ' s   -   ' ..
    (vote.my and ('Deine Wahl: ' .. choiceName(vote.my)) or 'CLICK TO VOTE')
  local w = math.min(W - 40, 40 + #text * 8)
  local p1 = vec2(math.floor((W - w) / 2), 20)
  local p2 = p1 + vec2(w, 40)
  local hov = inside(p1, p2)
  ui.drawRectFilled(p1, p2, C_BG, 8)
  ui.drawRect(p1, p2, hov and C_HOVER or C_LINE, 8, nil, hov and 2 or 1)
  ui.dwriteDrawText(text, 15, p1 + vec2(20, 11), hov and C_HOVER or C_TEXT)
  if click and hov then vote.hidden = false click = false end
end

local function drawVote()
  local sim = ac.getSim()
  local W, H = sim.windowWidth, sim.windowHeight
  local cols = math.min(5, #vote.choices)
  local rows = math.ceil(#vote.choices / cols)
  local cw, ch, gap, head = 230, 160, 12, 90
  local ww = cols * cw + (cols + 1) * gap
  local wh = head + rows * (ch + gap) + gap
  local o = vec2(math.floor((W - ww) / 2), math.floor(H * 0.10))

  ui.drawRectFilled(o, o + vec2(ww, wh), C_BG, 10)
  ui.drawImage(LOGO, o + vec2(gap, 8), o + vec2(gap + 230, 83))
  ui.dwriteDrawText('MAP VOTE', 26, o + vec2(gap + 250, 28), C_TEXT)
  ui.dwriteDrawText(vote.closeAt and 'Vote beendet' or (timeLeft() .. ' s'), 20, o + vec2(ww - 130, 32), C_DIM)
  local xh = inside(o + vec2(ww - 42, 26), o + vec2(ww - 10, 58))
  ui.dwriteDrawText('X', 22, o + vec2(ww - 33, 30), xh and C_HOVER or C_DIM)
  if click and xh then vote.hidden = true click = false return end

  for i, c in ipairs(vote.choices) do
    local p1 = o + vec2(gap + ((i - 1) % cols) * (cw + gap), head + math.floor((i - 1) / cols) * (ch + gap))
    local p2 = p1 + vec2(cw, ch)
    local hovered = inside(p1, p2)
    if click and hovered and not vote.closeAt then
      if not vote.demo then ac.sendChatMessage('/vt ' .. c.n) end
      vote.my = c.n
      vote.hidden = true
    end
    ui.drawRectFilled(p1, p2, C_CARD, 8)
    local imgH = ch - 36
    if c.img then ui.drawImage(c.img, p1 + vec2(4, 4), vec2(p2.x - 4, p1.y + imgH)) end
    local label = c.n .. '  ' .. c.name
    if #label > 30 then label = label:sub(1, 29) .. '...' end
    ui.dwriteDrawText(label, 14, vec2(p1.x + 8, p1.y + imgH + 8), C_TEXT)
    if vote.my == c.n then ui.drawRect(p1, p2, C_MINE, 8, nil, 3)
    elseif hovered then ui.drawRect(p1, p2, C_HOVER, 8, nil, 2) end
  end
end

-- ---------- Panels (Spieler-Menue / Admin) ----------
local panel = nil        -- nil | 'user' | 'admin'
local confirm = nil      -- { key=, t= } fuer "nochmal klicken zum Bestaetigen"

local function confirmed(key)
  if confirm and confirm.key == key and T - confirm.t < 4 then confirm = nil return true end
  confirm = { key = key, t = T }
  return false
end
local function isPending(key) return confirm and confirm.key == key and T - confirm.t < 4 end

local function drawPlayerList(o, w, onPick, keyPrefix, color)
  local list = players()
  if #list == 0 then
    ui.dwriteDrawText('Keine anderen Spieler online', 13, o, C_DIM)
    return 24
  end
  local y = 0
  for _, p in ipairs(list) do
    local key = keyPrefix .. p.sid
    local label = isPending(key) and ('Nochmal klicken: ' .. p.name) or p.name
    if button(o + vec2(0, y), vec2(w, 24), label, isPending(key) and C_WARN or color, 13) then
      if confirmed(key) then onPick(p) end
    end
    y = y + 28
  end
  return y
end

local function drawUserPanel(anchor)
  local w = 240
  local list = players()
  local h = 110 + math.max(1, #list) * 28
  local o = vec2(anchor.x, math.max(10, anchor.y - h - 6))
  ui.drawRectFilled(o, o + vec2(w, h), C_BG, 8)
  ui.drawRect(o, o + vec2(w, h), C_LINE, 8)
  ui.dwriteDrawText('VOTE / KICK REQUEST', 14, o + vec2(10, 8), C_TEXT)
  if button(o + vec2(10, 32), vec2(w - 20, 26), 'Map-Vote anfragen', C_TEXT, 13) then requestVote() end
  ui.dwriteDrawText('Kick anfragen (Spieler anklicken):', 12, o + vec2(10, 70), C_DIM)
  drawPlayerList(o + vec2(10, 90), w - 20, requestKick, 'kr', C_TEXT)
end

local function drawAdminPanel(anchor)
  local w = 300
  local list = players()
  local nP = math.max(1, #presets)
  local h = 150 + nP * 28 + math.max(1, #list) * 28 + (pendingSwitch and 30 or 0)
  local o = vec2(anchor.x, math.max(10, anchor.y - h - 6))
  ui.drawRectFilled(o, o + vec2(w, h), C_BG, 8)
  ui.drawRect(o, o + vec2(w, h), C_ADMIN, 8)
  ui.dwriteDrawText('ADMIN PANEL', 15, o + vec2(10, 8), C_ADMIN)

  local y = 34
  if button(o + vec2(10, y), vec2(135, 24), 'Vote starten', C_TEXT, 12) then startVote() end
  if button(o + vec2(155, y), vec2(135, 24), 'Vote beenden', C_TEXT, 12) then ac.sendChatMessage('/presetfinishvote') end
  y = y + 34

  if pendingSwitch then
    local left = math.max(0, math.ceil(pendingSwitch.at - T))
    if button(o + vec2(10, y), vec2(w - 20, 24), 'Wechsel in ' .. left .. ' s - abbrechen', C_WARN, 12) then
      ac.sendChatMessage('MAP CHANGE cancelled.')
      pendingSwitch = nil
    end
    y = y + 30
  end
  ui.dwriteDrawText('Map wechseln (2x klicken):', 12, o + vec2(10, y), C_DIM)
  if button(o + vec2(w - 90, y - 4), vec2(80, 20), 'Laden', C_DIM, 11) then refreshPresets() end
  y = y + 20
  if #presets == 0 then
    ui.dwriteDrawText(presetWait > 0 and 'Lade Liste...' or 'Auf "Laden" klicken', 12, o + vec2(10, y + 4), C_DIM)
    y = y + 28
  else
    for _, p in ipairs(presets) do
      local key = 'map' .. p.n
      local label = (isPending(key) and 'Nochmal klicken: ' or '') .. p.n .. '  ' .. p.name
      if #label > 40 then label = label:sub(1, 39) .. '...' end
      if button(o + vec2(10, y), vec2(w - 20, 24), label, isPending(key) and C_WARN or C_TEXT, 12) then
        if confirmed(key) then
          pendingSwitch = { n = p.n, name = p.name, at = T + SWITCH_DELAY }
          ac.sendChatMessage('MAP CHANGE: switching to ' .. p.name .. ' in ' .. SWITCH_DELAY .. ' seconds!')
        end
      end
      y = y + 28
    end
  end

  y = y + 6
  ui.dwriteDrawText('Spieler kicken (2x klicken):', 12, o + vec2(10, y), C_DIM)
  y = y + 20
  drawPlayerList(o + vec2(10, y), w - 20, function(p) ac.sendChatMessage('/kick ' .. p.kickArg) end, 'ak', C_WARN)
end

-- ---------- verschiebbare Buttons ----------
local store = nil
pcall(function() store = ac.storage({ bx = -1, by = -1 }) end)
local btn = { pos = nil, drag = false, grab = vec2(), downAt = nil, target = nil }
local BW, BH = 104, 24

local function drawButtons()
  local sim = ac.getSim()
  if not btn.pos then
    if store and store.bx >= 0 then btn.pos = vec2(store.bx, store.by)
    else btn.pos = vec2(8, math.floor(sim.windowHeight * 0.58)) end
  end
  local down = ui.mouseDown(ui.MouseButton.Left)

  local mainP1 = btn.pos
  local adminP1 = btn.pos - vec2(0, BH + 4)
  local hovMain = inside(mainP1, mainP1 + vec2(BW, BH))
  local hovAdmin = isAdmin and inside(adminP1, adminP1 + vec2(BW, BH))

  if click and (hovMain or hovAdmin) then
    btn.downAt = vec2(mouse.x, mouse.y)
    btn.grab = mouse - btn.pos
    btn.target = hovAdmin and 'admin' or 'main'
    click = false
  end
  if btn.downAt and down then
    if not btn.drag and (mouse - btn.downAt):length() > 4 then btn.drag = true end
    if btn.drag then
      btn.pos = vec2(math.max(0, math.min(sim.windowWidth - BW, mouse.x - btn.grab.x)),
                     math.max(BH + 4, math.min(sim.windowHeight - BH, mouse.y - btn.grab.y)))
    end
  elseif btn.downAt and not down then
    if btn.drag then
      if store then store.bx, store.by = btn.pos.x, btn.pos.y end
    elseif btn.target == 'admin' then
      panel = panel == 'admin' and nil or 'admin'
      if panel == 'admin' and #presets == 0 then refreshPresets() end
    else
      panel = panel == 'user' and nil or 'user'
    end
    btn.downAt, btn.drag, btn.target = nil, false, nil
  end

  mainP1 = btn.pos
  adminP1 = btn.pos - vec2(0, BH + 4)
  local active = btn.drag or hovMain or panel == 'user'
  ui.drawRectFilled(mainP1, mainP1 + vec2(BW, BH), C_BG, 6)
  ui.drawRect(mainP1, mainP1 + vec2(BW, BH), active and C_HOVER or C_LINE, 6, nil, active and 2 or 1)
  ui.dwriteDrawText('VOTE REQUEST', 12, mainP1 + vec2(11, 5), active and C_HOVER or C_TEXT)

  if isAdmin then
    local a = btn.drag or hovAdmin or panel == 'admin'
    ui.drawRectFilled(adminP1, adminP1 + vec2(BW, BH), C_BG, 6)
    ui.drawRect(adminP1, adminP1 + vec2(BW, BH), a and C_ADMIN or rgbm(1, 0.8, 0.2, 0.4), 6, nil, a and 2 or 1)
    ui.dwriteDrawText('ADMIN', 12, adminP1 + vec2(32, 5), C_ADMIN)
  end

  local top = isAdmin and adminP1 or mainP1
  if panel == 'user' then drawUserPanel(top)
  elseif panel == 'admin' and isAdmin then drawAdminPanel(top) end
end

function script.drawUI()
  mouse = ui.mousePos()
  local down = ui.mouseDown(ui.MouseButton.Left)
  click = down and not wasDown
  wasDown = down

  local ok, err = pcall(function()
    drawButtons()
    if voteOpen() then
      if vote.hidden then drawMini() else drawVote() end
    end
  end)
  if not ok and err ~= lastErr then
    lastErr = err
    ac.warn('[VoteUI] ' .. tostring(err))
    ac.setMessage('Vote UI Fehler', tostring(err))
  end
end
