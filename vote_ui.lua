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

-- ---------- Befehle senden ----------
-- ac.sendChatMessage gibt false zurueck, wenn zu schnell gesendet wird. Dann kurz warten und erneut senden.
local queue, lastTry = {}, -100
local function send(msg)
  if #queue == 0 and ac.sendChatMessage(msg) ~= false then return end
  queue[#queue + 1] = { msg = msg, at = T }
  lastTry = T
end
local function updateQueue()
  local q = queue[1]
  if not q or T - lastTry < 0.6 then return end
  lastTry = T
  if ac.sendChatMessage(q.msg) ~= false then
    table.remove(queue, 1)
  elseif T - q.at > 10 then
    table.remove(queue, 1)
    ac.setMessage('Admin', 'Command could not be sent: ' .. q.msg)
  end
end

-- ---------- Admin: Presetliste ----------
local presets = {}               -- { {n=, name=} }
local announce = nil             -- { name=, at= } fuer alle Spieler sichtbar
local pendingSwitch = nil        -- { n=, name=, at= }
local SWITCH_DELAY = 15
local presetWait = 0             -- Sekunden, in denen Antworten auf /presetlist gesammelt werden
local function refreshPresets()
  presets = {}
  presetWait = 4
  send('/presetlist')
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
    -- Format: " /presetuse 6 - CG SEQUOIA PARK"
    local pcmd, pn, pname = line:match('^%s*/(preset%a*)%s+(%d+)%s*[%-:%.%)]%s*(.+)$')
    if pcmd then
      local num = tonumber(pn)
      for _, q in ipairs(presets) do if q.n == num then return true end end
      presets[#presets + 1] = { n = num, name = (pname:gsub('%s+$', '')), cmd = '/' .. pcmd }
      table.sort(presets, function(a, b) return a.n < b.n end)
      return true
    end
    if low:find('list of all presets') then return true end
  end

  local n, name = line:match('/vt%s+(%d+)%s*[%-:%.%)]%s*(.+)$')
  if not n and collecting > 0 then
    n, name = line:match('^%s*(%d+)%s*[%-:%.%)]%s+(.+)$')
  end
  if n and vote then addChoice(n, name) collecting = 5 return true end

  -- Server kennt keinen Vote: Anzeige komplett verwerfen
  if low:find('no ongoing') then vote, prevVote = nil, nil collecting = 0 return false end
  -- nie einen alten Vote wiederherstellen, nur einen noch offenen wieder einblenden
  if low:find('already ongoing') then
    if vote then vote.hidden = false end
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
    lastVoteSeen = T
    collecting = 5
    return true
  end
  return false
end

local lastStart, lastRequest, lastKickReq = -100, -100, -100
local lastHelp, lastReport = -100, -100
local VOTE_INTERVAL = 30 * 60    -- wie "Interval Minutes" im Panel
local lastVoteSeen = nil

local startCheck = nil
local function startVote()
  if vote and not vote.closeAt and not vote.demo and T - vote.started < VOTE_SECONDS then
    vote.hidden = false
    ac.setMessage('Map-Vote', 'A vote is already running')
    return
  end
  if T - lastStart < 3 then return end
  lastStart = T
  startCheck = T + 6
  ac.setMessage('Map-Vote', 'Starting vote...')
  send('/presetstartvote')
end

local function requestVote()
  if T - lastRequest < 60 then
    ac.setMessage('Vote Request', 'Please wait ' .. math.ceil(60 - (T - lastRequest)) .. ' s')
    return
  end
  lastRequest = T
  ac.sendChatMessage('VOTE REQUEST: please start a map vote (admins: /presetstartvote)')
end

local function requestKick(p)
  if T - lastKickReq < 60 then
    ac.setMessage('Kick Request', 'Please wait ' .. math.ceil(60 - (T - lastKickReq)) .. ' s')
    return
  end
  lastKickReq = T
  ac.sendChatMessage('KICK REQUEST: ' .. p.name .. ' - admins please check')
end

local function cooldown(last, title)
  if T - last < 60 then
    ac.setMessage(title, 'Please wait ' .. math.ceil(60 - (T - last)) .. ' s')
    return true
  end
  return false
end

local function callAdmin()
  if cooldown(lastHelp, 'Call Admin') then return end
  lastHelp = T
  send('ADMIN REQUEST: ' .. (ac.getDriverName(0) or 'a player') .. ' needs an admin')
  ac.setMessage('Call Admin', 'Message sent')
end

local function reportPlayer(p)
  if cooldown(lastReport, 'Report Player') then return end
  lastReport = T
  send('REPORT: ' .. p.name .. ' - admins please check')
  ac.setMessage('Report Player', p.name .. ' has been reported')
end

local function toPits()
  local ok, res = pcall(function() return ac.tryToTeleportToPits() end)
  if not ok or res == false then
    ac.setMessage('Box', 'Teleport to pit not possible right now - use ESC > Return to pits')
  end
end

local function canTeleport()
  local ok, res = pcall(function() return physics.allowed() end)
  return ok and res == true
end

local function teleportTo(p)
  if not canTeleport() then
    ac.setMessage('Teleport', 'The server does not allow teleporting to players')
    return
  end
  local me, car = ac.getCar(0), ac.getCar(p.idx)
  if not me or not car or not car.isConnected then return end
  if me.speedKmh > 30 then ac.setMessage('Teleport', 'Slow down below 30 km/h first') return end
  local pos = car.position - car.look * 8      -- 8 m hinter dem Spieler
  local ok, err = pcall(function() physics.setCarPosition(0, pos, -car.look) end)
  if not ok then
    ac.warn('[VoteUI] teleport: ' .. tostring(err))
    ac.setMessage('Teleport', 'Teleport failed')
  end
end

-- Vote-Zaehler ueber CSP Online-Events (unsichtbar, kein Chat)
local function ownKey()
  local c = ac.getCar(0)
  return tostring(c and c.sessionID or 'me')
end
local tallyEvent = nil
local okEv, errEv = pcall(function()
  tallyEvent = ac.OnlineEvent({
    ac.StructItem.key('enjoyVoteTally1'),
    choice = ac.StructItem.int16(),
  }, function(sender, data)
    if not vote or vote.closeAt then return end
    vote.tally = vote.tally or {}
    vote.tally[sender and tostring(sender.sessionID) or 'srv'] = data.choice
  end)
end)
if not okEv then ac.warn('[VoteUI] OnlineEvent: ' .. tostring(errEv)) end

local function castTally(n)
  if not vote then return end
  vote.tally = vote.tally or {}
  vote.tally[ownKey()] = n
  if tallyEvent and not vote.demo then
    local ok, err = pcall(function() tallyEvent({ choice = n }) end)
    if not ok then ac.warn('[VoteUI] tally send: ' .. tostring(err)) end
  end
end

local function onChat(message, senderCarIndex, senderSessionID)
  local msg = tostring(message)
  if msg:match('^#VT %d+$') then return true end   -- alte Zaehler-Nachrichten ausblenden
  local mine = senderCarIndex == 0
  if mine and msg:lower():match('^%s*!vote%s*$') then startVote() return false end
  if mine and msg:find('!vtdemo', 1, true) then
    vote = { choices = {}, started = T, demo = true, hidden = true }
    for i, n in ipairs({ 'Stay on current track.', 'LD Matsuri Nagoya Shipyard', 'Flowpoint Valley', 'DCZSandStorm',
      'kb3k__silver_spine', 'Kunitomi Circuit', 'Kalahari', 'CG SEQUOIA PARK' }) do addChoice(i - 1, n) end
    return false
  end
  local an, secs = msg:match('^MAP CHANGE: switching to (.+) in (%d+) seconds!')
  if an then announce = { name = an, at = T + tonumber(secs) } return false end
  if msg:find('^MAP CHANGE cancelled') then announce = nil return false end
  if msg == 'MAP VOTE cancelled.' then vote, prevVote = nil, nil collecting = 0 return false end
  if senderCarIndex ~= nil and senderCarIndex >= 0 then   -- nur Server-Nachrichten auswerten
    if isAdmin and (msg:find('^ADMIN REQUEST:') or msg:find('^REPORT:') or msg:find('^KICK REQUEST:')) then
      ac.setMessage('Admin', msg)
    end
    return false
  end
  local hide = false
  for line in msg:gmatch('[^\r\n]+') do
    if parseLine(line) then hide = true end
  end
  return hide
end

ac.onChatMessage(function(message, senderCarIndex, senderSessionID)
  local ok, res = pcall(onChat, message, senderCarIndex, senderSessionID)
  if not ok then ac.warn('[VoteUI] chat error: ' .. tostring(res)) return false end
  return res == true
end)

function script.update(dt)
  T = T + dt
  if updateTimeFixRef then updateTimeFixRef() end
  updateQueue()
  if startCheck then
    if vote and vote.started >= lastStart then
      startCheck = nil
    elseif T > startCheck then
      startCheck = nil
      ac.setMessage('Map-Vote', 'No vote started. If the vote plugin is stuck, a server restart helps.')
    end
  end
  if collecting > 0 then collecting = collecting - dt end
  if presetWait > 0 then presetWait = presetWait - dt end
  if announce and T > announce.at + 30 then announce = nil end
  if pendingSwitch and T >= pendingSwitch.at then
    ac.sendChatMessage((pendingSwitch.cmd or '/presetuse') .. ' ' .. pendingSwitch.n)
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
  local sim = ac.getSim()
  local W = sim.windowWidth
  local text = 'MAP VOTE  ' .. timeLeft() .. ' s   -   ' ..
    (vote.my and ('Your choice: ' .. choiceName(vote.my)) or 'CLICK TO VOTE')
  local w = math.min(W - 40, 40 + #text * 8)
  local p1 = vec2(math.floor((W - w) / 2), math.floor(sim.windowHeight * 0.25))
  local p2 = p1 + vec2(w, 40)
  local hov = inside(p1, p2)
  ui.drawRectFilled(p1, p2, C_BG, 8)
  -- Zeitbalken im Hintergrund (laeuft von voll nach leer)
  local frac = math.max(0, math.min(1, (VOTE_SECONDS - (T - vote.started)) / VOTE_SECONDS))
  if frac > 0 then
    ui.drawRectFilled(p1, vec2(p1.x + math.max(16, w * frac), p2.y), rgbm(0.85, 0.1, 0.45, 0.55), 8)
  end
  ui.drawRect(p1, p2, hov and C_HOVER or C_LINE, 8, nil, hov and 2 or 1)
  ui.dwriteDrawText(text, 15, p1 + vec2(20, 11), C_TEXT)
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
  ui.dwriteDrawText(vote.closeAt and 'Vote closed' or (timeLeft() .. ' s'), 20, o + vec2(ww - 130, 32), C_DIM)
  local xh = inside(o + vec2(ww - 42, 26), o + vec2(ww - 10, 58))
  ui.dwriteDrawText('X', 22, o + vec2(ww - 33, 30), xh and C_HOVER or C_DIM)
  if click and xh then vote.hidden = true click = false return end

  for i, c in ipairs(vote.choices) do
    local p1 = o + vec2(gap + ((i - 1) % cols) * (cw + gap), head + math.floor((i - 1) / cols) * (ch + gap))
    local p2 = p1 + vec2(cw, ch)
    local hovered = inside(p1, p2)
    if click and hovered and not vote.closeAt then
      if not vote.demo then ac.sendChatMessage('/vt ' .. c.n) end
      castTally(c.n)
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
    -- Anzahl Stimmen oben rechts
    local cnt = 0
    for _, v in pairs(vote.tally or {}) do if v == c.n then cnt = cnt + 1 end end
    local b1 = vec2(p2.x - 38, p1.y + 8)
    ui.drawRectFilled(b1, b1 + vec2(30, 26), cnt > 0 and rgbm(0.85, 0.1, 0.35, 0.95) or rgbm(0, 0, 0, 0.6), 13)
    ui.dwriteDrawText(tostring(cnt), 15, b1 + vec2(cnt >= 10 and 6 or 10, 4), C_TEXT)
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

local PER_PAGE = 6
local page = { user = 1, admin = 1 }

-- Spielerliste: Name, darunter eine Reihe Knoepfe. actions = { {label, fn, confirm, color} }
local function listHeight()
  local n = #players()
  if n == 0 then return 24 end
  return math.min(n, PER_PAGE) * 46 + (n > PER_PAGE and 28 or 0)
end

local function panelPos(anchor, w, h)
  local sim = ac.getSim()
  local x = math.max(0, math.min(anchor.x, sim.windowWidth - w))
  local y = anchor.y - h - 6
  if y < 10 then
    y = anchor.y + (isAdmin and 58 or 30)     -- unter die Buttons
    if y + h > sim.windowHeight then
      y = math.max(10, sim.windowHeight - h - 10)
      x = anchor.x + 112                       -- neben die Buttons
      if x + w > sim.windowWidth then x = math.max(0, anchor.x - w - 8) end
    end
  end
  return vec2(x, y)
end

local function drawPlayerList(o, w, which, actions)
  local list = players()
  if #list == 0 then
    ui.dwriteDrawText('No other players online', 13, o, C_DIM)
    return
  end
  local pages = math.ceil(#list / PER_PAGE)
  page[which] = math.max(1, math.min(page[which], pages))
  local y = 0
  local bw = math.floor((w - (#actions - 1) * 4) / #actions)
  for i = (page[which] - 1) * PER_PAGE + 1, math.min(#list, page[which] * PER_PAGE) do
    local p = list[i]
    ui.dwriteDrawText(p.name, 12, o + vec2(2, y), C_TEXT)
    for j, act in ipairs(actions) do
      local key = which .. j .. ':' .. p.sid
      local pending = isPending(key)
      local label = type(act[1]) == 'function' and act[1](p) or act[1]
      if button(o + vec2((j - 1) * (bw + 4), y + 17), vec2(bw, 22), pending and 'Sure?' or label,
          pending and C_WARN or act[4], 11) then
        if not act[3] or confirmed(key) then act[2](p) end
      end
    end
    y = y + 46
  end
  if pages > 1 then
    if button(o + vec2(0, y), vec2(60, 22), '<', C_DIM, 12) then page[which] = page[which] - 1 end
    ui.dwriteDrawText(page[which] .. ' / ' .. pages, 12, o + vec2(w / 2 - 12, y + 4), C_DIM)
    if button(o + vec2(w - 60, y), vec2(60, 22), '>', C_DIM, 12) then page[which] = page[which] + 1 end
  end
end

local DISCORD = 'https://discord.gg/kZxUpdwwDR'
local mapPicker = false

local function closeX(o, w)
  local p1, p2 = o + vec2(w - 26, 6), o + vec2(w - 6, 26)
  local h = inside(p1, p2)
  ui.dwriteDrawText('X', 14, o + vec2(w - 20, 7), h and C_HOVER or C_DIM)
  if click and h then click = false return true end
  return false
end

local discordCopiedAt = -100
local function openDiscord()
  -- Link immer in die Zwischenablage (funktioniert auch, wenn Online-Skripte keine Webseiten oeffnen duerfen)
  local copied = pcall(function() ui.setClipboardText(DISCORD) end)
  local opened = false
  for _, f in ipairs({
    function() os.openURL(DISCORD) end,
    function() os.openURL(DISCORD, false) end,
    function() ac.openURL(DISCORD) end,
  }) do
    local ok, err = pcall(f)
    if ok then opened = true break else ac.warn('[VoteUI] openURL: ' .. tostring(err)) end
  end
  discordCopiedAt = T
  ac.setMessage('Discord', (copied and 'Link copied - paste into your browser with Ctrl+V: ' or '') .. DISCORD)
  ac.log('[VoteUI] discord copied=' .. tostring(copied) .. ' opened=' .. tostring(opened))
end

local function startSwitch(p)
  pendingSwitch = { n = p.n, name = p.name, cmd = p.cmd, at = T + SWITCH_DELAY }
  ac.sendChatMessage('MAP CHANGE: switching to ' .. p.name .. ' in ' .. SWITCH_DELAY .. ' seconds!')
end

local function cancelSwitch()
  pendingSwitch = nil
  ac.sendChatMessage('MAP CHANGE cancelled.')
end

local WEATHER_NAMES = {
  [3] = 'Light Drizzle', [15] = 'Clear', [16] = 'Few Clouds', [17] = 'Scattered Clouds',
  [18] = 'Broken Clouds', [19] = 'Overcast', [20] = 'Fog', [21] = 'Morning Mist',
}

local function weatherName()
  local ok, t = pcall(function() return ac.getSim().weatherType end)
  return ok and WEATHER_NAMES[tonumber(t)] or '-'
end

local function mapName()
  local ok, n = pcall(function() return ac.getTrackName() end)
  return ok and n or '-'
end

-- Der Client kennt den Server-Timer nicht: geschaetzt ab dem letzten Vote,
-- vorher ab Sessionstart (erster Vote nach Intervall minus Vote-Dauer).
local function nextVoteText()
  if voteOpen() then return 'running now' end
  local left = nil
  if lastVoteSeen then
    left = VOTE_INTERVAL - (T - lastVoteSeen)
  else
    local ok, ms = pcall(function() return ac.getSim().currentSessionTime end)
    if ok and ms and ms >= 0 then left = VOTE_INTERVAL - VOTE_SECONDS - ms / 1000 end
  end
  if not left or left <= 0 then return '-' end
  return string.format('approx. %d:%02d', math.floor(left / 60), math.floor(left % 60))
end

-- ---------- Willkommen & Regeln ----------
local welcomeOpen = true
local RULES = {
  "Dont throw random 360s",
  "Dont worry about hitting as long as you dont run into people",
  "Give space in Transitions",
  "Dont sit in the middle of the Track",
  "Pit Teleport and more in Menu at the Side",
  "M for Menu",
  "Drag and Drop the Menu to Move it, let me know when something is not working correctly.",
}
local WW, WH = 640, 408
local function welcomePos()
  local sim = ac.getSim()
  return vec2(math.floor((sim.windowWidth - WW) / 2), math.floor(sim.windowHeight * 0.28))
end

local function drawWelcome()
  local o = welcomePos()
  ui.drawRectFilled(o, o + vec2(WW, WH), C_BG, 10)
  ui.drawRect(o, o + vec2(WW, WH), C_HOVER, 10, nil, 2)
  ui.dwriteDrawText('WELCOME TO', 22, o + vec2(20, 38), C_TEXT)
  ui.drawImage(LOGO, o + vec2(175, 14), o + vec2(405, 89))
  if closeX(o, WW) then welcomeOpen = false return end
  ui.dwriteDrawText('RULES', 14, o + vec2(20, 108), C_HOVER)
  for i, r in ipairs(RULES) do
    ui.dwriteDrawText('- ' .. r, 14, o + vec2(20, 108 + i * 24), C_TEXT)
  end
  ui.dwriteDrawText('Custom Cars in Discord, Server has no Checksum', 14, o + vec2(20, 306), C_ADMIN)
  ui.dwriteDrawText('discord.gg/kZxUpdwwDR', 13, o + vec2(20, 330), C_DIM)
  local dLabel = (T - discordCopiedAt < 5) and 'Link copied! (Ctrl+V)' or 'Join Discord'
  if button(o + vec2(20, 358), vec2(290, 34), dLabel, rgbm(0.55, 0.6, 1, 1), 14) then openDiscord() end
  if button(o + vec2(330, 358), vec2(290, 34), 'Understood, Drive', C_MINE, 14) then welcomeOpen = false end
end

local function drawUserPanel(anchor)
  local w = 270
  local h = 254 + listHeight()
  local o = panelPos(anchor, w, h)
  ui.drawRectFilled(o, o + vec2(w, h), C_BG, 8)
  ui.drawRect(o, o + vec2(w, h), C_LINE, 8)
  ui.dwriteDrawText('MENU', 15, o + vec2(10, 8), C_TEXT)
  if closeX(o, w) then panel = nil return end

  ui.dwriteDrawText('Map: ' .. mapName(), 12, o + vec2(10, 34), C_TEXT)
  ui.dwriteDrawText('Weather: ' .. weatherName(), 12, o + vec2(10, 52), C_DIM)
  ui.dwriteDrawText('Next vote: ' .. nextVoteText(), 12, o + vec2(10, 70), C_DIM)

  local y = 94
  local half = math.floor((w - 26) / 2)
  if button(o + vec2(10, y), vec2(half, 26), 'Teleport to Pit', C_MINE, 13) then toPits() end
  if button(o + vec2(16 + half, y), vec2(half, 26), 'Call Admin', C_ADMIN, 13) then callAdmin() end
  y = y + 32
  if button(o + vec2(10, y), vec2(w - 20, 26), 'Request Map Vote', C_TEXT, 13) then requestVote() end
  y = y + 32
  if button(o + vec2(10, y), vec2(half, 26), 'Rules', C_TEXT, 13) then welcomeOpen = true panel = nil end
  local dLabel = (T - discordCopiedAt < 5) and 'Copied!' or 'Discord'
  if button(o + vec2(16 + half, y), vec2(half, 26), dLabel, rgbm(0.55, 0.6, 1, 1), 13) then openDiscord() end
  y = y + 36
  ui.dwriteDrawText('Players (key M opens the menu)', 11, o + vec2(10, y), C_DIM)
  local tpColor = canTeleport() and C_TEXT or C_DIM
  drawPlayerList(o + vec2(10, y + 20), w - 20, 'user', {
    { 'Teleport', teleportTo, false, tpColor },
    { 'Report', reportPlayer, true, C_TEXT },
    { 'Kick Req.', requestKick, true, C_TEXT },
  })
end

-- ---------- Admin: Wetter & Uhrzeit ----------
-- Nur zur Laufzeit: /setcspweather und /settime aendern das Rennen nicht.
-- Beim naechsten Map-Wechsel gilt wieder die gespeicherte Zeit (17:30).
local WEATHERS = {
  { 'Clear', 'Clear' }, { 'FewClouds', 'Few Clouds' }, { 'ScatteredClouds', 'Scattered Clouds' },
  { 'BrokenClouds', 'Broken Clouds' }, { 'Mist', 'Morning Mist' }, { 'LightDrizzle', 'Light Drizzle' },
}
local TIMES = {
  { '07:15', 'Sunrise 07:15' }, { '08:00', 'Morning 08:00' }, { '12:00', 'Noon 12:00' },
  { '16:00', 'Afternoon 16:00' }, { '17:30', 'Default 17:30' }, { '18:30', 'Evening 18:30' },
}
local lastWeather = nil

local function setWeather(i)
  lastWeather = i
  ac.sendChatMessage('/setcspweather ' .. WEATHERS[i][1] .. ' 30')
end

local function changeWeather()
  local i = math.random(#WEATHERS - 1)              -- ohne Niesel
  if i == lastWeather then i = i % (#WEATHERS - 1) + 1 end
  setWeather(i)
end

-- /settime meint Serverzeit, die je nach Strecke von der Uhr im Spiel abweicht.
-- Deshalb: senden, kurz warten, Abweichung an der eigenen Uhr messen, einmal korrigieren.
local timeFix = nil                               -- { want=Minuten, at=T }
local function sendMinutes(m)
  m = math.floor(m) % 1440
  ac.sendChatMessage(string.format('/settime %02d:%02d', math.floor(m / 60), m % 60))
end
local function clientMinutes()
  local sim = ac.getSim()
  return sim.timeHours * 60 + sim.timeMinutes
end

local function setTime(hhmm)
  local h, m = hhmm:match('(%d+):(%d+)')
  local want = tonumber(h) * 60 + tonumber(m)
  timeFix = { want = want, at = T + 4 }
  sendMinutes(want)
end

local function shiftTime(minutes)
  local m = math.max(7 * 60, math.min(18 * 60 + 45, clientMinutes() + minutes))
  setTime(string.format('%02d:%02d', math.floor(m / 60), m % 60))
end

local function updateTimeFix()
  if not timeFix or T < timeFix.at then return end
  local off = (clientMinutes() - timeFix.want + 720) % 1440 - 720
  if math.abs(off) > 3 then sendMinutes(timeFix.want - off) end
  timeFix = nil
end

updateTimeFixRef = updateTimeFix

local function drawWeatherPanel(anchor)
  local w, h = 300, 314
  local o = panelPos(anchor, w, h)
  ui.drawRectFilled(o, o + vec2(w, h), C_BG, 8)
  ui.drawRect(o, o + vec2(w, h), C_ADMIN, 8)
  local sim = ac.getSim()
  ui.dwriteDrawText(string.format('WEATHER & TIME   %02d:%02d', sim.timeHours, sim.timeMinutes), 15, o + vec2(10, 8), C_ADMIN)
  if closeX(o, w) then panel = nil return end

  local y = 34
  if button(o + vec2(10, y), vec2(w - 20, 26), 'Change Weather', C_ADMIN, 13) then changeWeather() end
  y = y + 34
  ui.dwriteDrawText('Weather', 12, o + vec2(10, y), C_DIM)
  y = y + 18
  for i, v in ipairs(WEATHERS) do
    local p = o + vec2(10 + ((i - 1) % 2) * 145, y + math.floor((i - 1) / 2) * 28)
    if button(p, vec2(135, 24), v[2], C_TEXT, 12) then setWeather(i) end
  end
  y = y + 3 * 28 + 6
  ui.dwriteDrawText('Time (until next map change)', 12, o + vec2(10, y), C_DIM)
  y = y + 18
  for i, v in ipairs(TIMES) do
    local p = o + vec2(10 + ((i - 1) % 2) * 145, y + math.floor((i - 1) / 2) * 28)
    if button(p, vec2(135, 24), v[2], C_TEXT, 12) then setTime(v[1]) end
  end
  y = y + 3 * 28
  if button(o + vec2(10, y), vec2(135, 24), '- 30 min', C_DIM, 12) then shiftTime(-30) end
  if button(o + vec2(155, y), vec2(135, 24), '+ 30 min', C_DIM, 12) then shiftTime(30) end
end

-- Ansagen an alle. Keine Woerter wie "cancel"/"won" verwenden, die die Vote-Anzeige auswertet.
local SAYINGS = {
  { 'No Ramming', 'Please dont run into people!' },
  { 'Keep Distance', 'Give space in transitions!' },
  { 'Clear Track', 'Dont sit in the middle of the track!' },
  { 'Restart 5 min', 'Server restart in 5 minutes!' },
}
local lights = {}

local function drawAdminPanel(anchor)
  local w = 300
  local h = 254 + listHeight() + (pendingSwitch and 30 or 0)
  local o = panelPos(anchor, w, h)
  ui.drawRectFilled(o, o + vec2(w, h), C_BG, 8)
  ui.drawRect(o, o + vec2(w, h), C_ADMIN, 8)
  ui.dwriteDrawText('ADMIN PANEL', 15, o + vec2(10, 8), C_ADMIN)
  if closeX(o, w) then panel = nil return end

  local y = 34
  if button(o + vec2(10, y), vec2(135, 24), 'Start Vote', C_TEXT, 12) then startVote() end
  if button(o + vec2(155, y), vec2(135, 24), 'Cancel Vote', C_TEXT, 12) then send('/presetcancelvote')
    send('MAP VOTE cancelled.')   -- schliesst die Anzeige bei allen
    vote, prevVote, collecting, startCheck, lastStart = nil, nil, 0, nil, -100
  end
  y = y + 32
  if button(o + vec2(10, y), vec2(w - 20, 26), 'Change Map...', C_ADMIN, 13) then
    mapPicker = true
    refreshPresets()   -- Nummern immer frisch holen
  end
  y = y + 32
  if button(o + vec2(10, y), vec2(w - 20, 26), 'Weather & Time...', C_ADMIN, 13) then panel = 'weather' end
  y = y + 32
  if pendingSwitch then
    local left = math.max(0, math.ceil(pendingSwitch.at - T))
    if button(o + vec2(10, y), vec2(w - 20, 24), 'CANCEL change (' .. left .. ' s)', C_WARN, 12) then cancelSwitch() end
    y = y + 30
  end
  ui.dwriteDrawText('Message to all:', 12, o + vec2(10, y + 2), C_DIM)
  y = y + 20
  for i, v in ipairs(SAYINGS) do
    local p = o + vec2(10 + ((i - 1) % 2) * 145, y + math.floor((i - 1) / 2) * 28)
    if button(p, vec2(135, 24), v[1], C_TEXT, 12) then send('/say ' .. v[2]) end
  end
  y = y + 2 * 28 + 4
  ui.dwriteDrawText('Players:', 12, o + vec2(10, y), C_DIM)
  drawPlayerList(o + vec2(10, y + 20), w - 20, 'admin', {
    { 'To Pit', function(p) send('/pit ' .. p.kickArg) end, false, C_TEXT },
    { function(p) return lights[p.sid] and 'Lights off' or 'Lights on' end, function(p)
        lights[p.sid] = not lights[p.sid]
        send('/forcelights ' .. (lights[p.sid] and 'on ' or 'off ') .. p.kickArg)
      end, false, C_TEXT },
    { 'Kick', function(p) send('/kick ' .. p.kickArg) end, true, C_WARN },
    { 'Ban', function(p) send('/ban ' .. p.kickArg) end, true, C_WARN },
  })
end

-- Admin: Map-Auswahl mit Vorschaubildern (wie beim Vote)
local function drawMapPicker()
  local sim = ac.getSim()
  local W, H = sim.windowWidth, sim.windowHeight
  local n = math.max(1, #presets)
  local cols = math.min(5, n)
  local rows = math.ceil(n / cols)
  local cw, ch, gap, head = 230, 160, 12, 90
  local ww = math.max(cols * cw + (cols + 1) * gap, 600)
  local wh = head + rows * (ch + gap) + gap + (pendingSwitch and 40 or 0)
  local o = vec2(math.floor((W - ww) / 2), math.floor(H * 0.10))

  ui.drawRectFilled(o, o + vec2(ww, wh), C_BG, 10)
  ui.drawRect(o, o + vec2(ww, wh), C_ADMIN, 10)
  ui.drawImage(LOGO, o + vec2(gap, 8), o + vec2(gap + 230, 83))
  ui.dwriteDrawText('CHANGE MAP', 26, o + vec2(gap + 250, 28), C_ADMIN)
  if button(o + vec2(ww - 140, 28), vec2(80, 24), 'Reload', C_DIM, 12) then refreshPresets() end
  local xh = inside(o + vec2(ww - 42, 26), o + vec2(ww - 10, 58))
  ui.dwriteDrawText('X', 22, o + vec2(ww - 33, 30), xh and C_HOVER or C_DIM)
  if click and xh then mapPicker = false click = false return end

  if #presets == 0 then
    ui.dwriteDrawText(presetWait > 0 and 'Loading map list...' or 'No list received - click "Reload"', 16,
      o + vec2(gap + 10, head + 20), C_DIM)
  end
  for i, p in ipairs(presets) do
    local p1 = o + vec2(gap + ((i - 1) % cols) * (cw + gap), head + math.floor((i - 1) / cols) * (ch + gap))
    local p2 = p1 + vec2(cw, ch)
    local hovered = inside(p1, p2)
    if click and hovered and not pendingSwitch then startSwitch(p) click = false end
    ui.drawRectFilled(p1, p2, C_CARD, 8)
    local imgH = ch - 36
    local img = previewUrl(p.name)
    if img then ui.drawImage(img, p1 + vec2(4, 4), vec2(p2.x - 4, p1.y + imgH)) end
    local label = p.n .. '  ' .. p.name
    if #label > 30 then label = label:sub(1, 29) .. '...' end
    ui.dwriteDrawText(label, 14, vec2(p1.x + 8, p1.y + imgH + 8), C_TEXT)
    if pendingSwitch and pendingSwitch.n == p.n then ui.drawRect(p1, p2, C_ADMIN, 8, nil, 3)
    elseif hovered and not pendingSwitch then ui.drawRect(p1, p2, C_HOVER, 8, nil, 2) end
  end
  if pendingSwitch then
    local left = math.max(0, math.ceil(pendingSwitch.at - T))
    if button(o + vec2(gap, wh - 40), vec2(ww - 2 * gap, 30),
      'Switching to ' .. pendingSwitch.name .. ' in ' .. left .. ' s   -   CANCEL', C_WARN, 14) then cancelSwitch() end
  end
end

-- Leiste fuer alle: angekuendigter Map-Wechsel
local function drawAnnounce()
  local W = ac.getSim().windowWidth
  local left = math.max(0, math.ceil(announce.at - T))
  local text = 'MAP CHANGE  ->  ' .. announce.name .. '   in ' .. left .. ' s'
  local w = 60 + #text * 8
  local p1 = vec2(math.floor((W - w) / 2), math.floor(ac.getSim().windowHeight * 0.25) + 48)
  ui.drawRectFilled(p1, p1 + vec2(w, 36), C_BG, 8)
  ui.drawRect(p1, p1 + vec2(w, 36), C_ADMIN, 8, nil, 2)
  ui.dwriteDrawText(text, 15, p1 + vec2(30, 9), C_ADMIN)
end

-- ---------- verschiebbare Buttons ----------
local store = nil
pcall(function() store = ac.storage({ bx = -1, by = -1 }) end)
local btn = { pos = nil, drag = false, grab = vec2(), downAt = nil, target = nil }
local BW, BH = 104, 24

local menuKey = nil
pcall(function() menuKey = ac.ControlButton('enjoy.voteui/Menu', { keyboard = { key = ui.KeyIndex.M } }) end)
local lastHotkey = -100
local function checkHotkey()       -- M oeffnet und schliesst das Menu, fuer alle Spieler
  local okUi, typing = pcall(function() return ac.getUI().wantCaptureKeyboard end)
  if okUi and typing then return end     -- nicht beim Tippen im Chat
  local ok1, a = pcall(function() return menuKey and menuKey:pressed() end)
  local ok2, b = pcall(function() return ui.keyboardButtonPressed(ui.KeyIndex.M, false) end)
  if ((ok1 and a) or (ok2 and b)) and T - lastHotkey > 0.25 then
    lastHotkey = T
    if panel == 'user' then panel = nil else panel = 'user' end
  end
end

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
      panel = (panel ~= 'admin' and panel ~= 'weather') and 'admin' or nil
      if panel == 'admin' and #presets == 0 then refreshPresets() end
    else
      if panel == 'user' then panel = nil else panel = 'user' end
    end
    btn.downAt, btn.drag, btn.target = nil, false, nil
  end

  mainP1 = btn.pos
  adminP1 = btn.pos - vec2(0, BH + 4)
  local active = btn.drag or hovMain or panel == 'user'
  ui.drawRectFilled(mainP1, mainP1 + vec2(BW, BH), C_BG, 6)
  ui.drawRect(mainP1, mainP1 + vec2(BW, BH), active and C_HOVER or C_LINE, 6, nil, active and 2 or 1)
  ui.dwriteDrawText('MENU', 12, mainP1 + vec2(34, 5), active and C_HOVER or C_TEXT)

  if isAdmin then
    local a = btn.drag or hovAdmin or panel == 'admin'
    ui.drawRectFilled(adminP1, adminP1 + vec2(BW, BH), C_BG, 6)
    ui.drawRect(adminP1, adminP1 + vec2(BW, BH), a and C_ADMIN or rgbm(1, 0.8, 0.2, 0.4), 6, nil, a and 2 or 1)
    ui.dwriteDrawText('ADMIN', 12, adminP1 + vec2(32, 5), C_ADMIN)
  end

  local top = isAdmin and adminP1 or mainP1
  if panel == 'user' then drawUserPanel(top)
  elseif panel == 'admin' and isAdmin then drawAdminPanel(top)
  elseif panel == 'weather' and isAdmin then drawWeatherPanel(top) end
end

function script.drawUI()
  mouse = ui.mousePos()
  local down = ui.mouseDown(ui.MouseButton.Left)
  click = down and not wasDown
  wasDown = down

  local ok, err = pcall(function()
    checkHotkey()
    -- Klicks im Willkommensfenster nicht an Elemente dahinter durchreichen
    local welcomeClick = false
    if welcomeOpen and click then
      local o = welcomePos()
      if inside(o, o + vec2(WW, WH)) then welcomeClick, click = true, false end
    end
    drawButtons()
    if announce and announce.at - T > -3 then drawAnnounce() end
    if mapPicker and isAdmin then drawMapPicker() end
    if voteOpen() and not mapPicker then
      if vote.hidden then drawMini() else drawVote() end
    end
    if welcomeOpen then
      click = welcomeClick
      drawWelcome()
    end
  end)
  if not ok and err ~= lastErr then
    lastErr = err
    ac.warn('[VoteUI] ' .. tostring(err))
    ac.setMessage('Vote UI error', tostring(err))
  end
end
