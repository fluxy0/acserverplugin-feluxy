-- Track Vote UI fuer AssettoServer VotingPresetPlugin (CSP Online-Skript)
-- Oeffnet beim Map-Vote ein Pop-up mit Vorschaubildern; ein Klick schickt "/vt <nummer>".

local VOTE_SECONDS = 90          -- wie "Voting Duration Seconds" im Panel
local CMD = '/vt '
local BASE = 'https://raw.githubusercontent.com/fluxy0/acserverplugin-feluxy/main/'
local LOGO = BASE .. 'logo.png'

local vote = nil                 -- { choices = { {n=, name=, img=} }, started=, my= }
local collecting = 0             -- Sekunden, in denen nach dem Header noch Auswahl-Zeilen kommen duerfen
local trackIndex = nil
local prevVote = nil
local startVote
local T = 0                      -- eigene Uhr (Sekunden)
local lastErr = nil
ac.setMessage('Vote UI', 'geladen - Test: !vtdemo in den Chat schreiben')

-- ---------- Strecken-Index (Vorschaubilder aus content/tracks) ----------
local function norm(s)
  local r = (s or ''):lower():gsub('[^%w]', '')
  return r
end

local function findPreview(dir)
  if io.fileExists(dir .. '/ui/preview.png') then return dir .. '/ui/preview.png' end
  local subs = io.scanDir(dir .. '/ui', '*') or {}
  for _, s in ipairs(subs) do
    local p = dir .. '/ui/' .. s .. '/preview.png'
    if io.fileExists(p) then return p end
  end
  return nil
end

local function readUiName(dir)
  local f = dir .. '/ui/ui_track.json'
  if not io.fileExists(f) then
    local subs = io.scanDir(dir .. '/ui', '*') or {}
    for _, s in ipairs(subs) do
      local p = dir .. '/ui/' .. s .. '/ui_track.json'
      if io.fileExists(p) then f = p break end
    end
  end
  local data = io.fileExists(f) and io.load(f) or nil
  return data and data:match('"name"%s*:%s*"(.-)"') or nil
end

local function buildIndex()
  trackIndex = {}
  local root = ac.getFolder(ac.FolderID.ContentTracks)
  for _, folder in ipairs(io.scanDir(root, '*') or {}) do
    local dir = root .. '/' .. folder
    trackIndex[#trackIndex + 1] = { key = norm(folder), uiKey = nil, dir = dir }
  end
end

local function previewFor(name)
  if not trackIndex then buildIndex() end
  if name:lower():find('^stay') then
    local id = norm(ac.getTrackID and ac.getTrackID() or '')
    for _, t in ipairs(trackIndex) do
      if id ~= '' and t.key == id then return findPreview(t.dir) end
    end
    return nil
  end
  -- Kandidaten: Name vor " - 16 cars", Inhalt von Klammern
  local base = name:gsub('%s+%-%s+%d+%s+cars?.*$', '')
  local cands = { norm(base) }
  for inner in base:gmatch('%((.-)%)') do cands[#cands + 1] = norm(inner) end
  cands[#cands + 1] = norm(base:gsub('%b()', ''))
  -- 1) Ordnername exakt
  for _, c in ipairs(cands) do
    for _, t in ipairs(trackIndex) do
      if c ~= '' and t.key == c then return findPreview(t.dir) end
    end
  end
  -- 2) Anzeigename aus ui_track.json (wird erst hier gelesen und gemerkt)
  for _, t in ipairs(trackIndex) do
    if t.uiKey == nil then t.uiKey = norm(readUiName(t.dir) or '') end
    for _, c in ipairs(cands) do
      if c ~= '' and t.uiKey == c then return findPreview(t.dir) end
    end
  end
  -- 3) enthaelt
  for _, c in ipairs(cands) do
    if #c >= 5 then
      for _, t in ipairs(trackIndex) do
        if t.key:find(c, 1, true) or c:find(t.key, 1, true) and #t.key >= 5 then
          return findPreview(t.dir)
        end
      end
    end
  end
  return nil
end

-- ---------- Chat auswerten ----------
local function addChoice(n, name)
  if not vote then return end
  n = tonumber(n)
  for _, c in ipairs(vote.choices) do if c.n == n then return end end
  name = name:gsub('^%s+', ''):gsub('%s+$', '')
  -- Vorschaubild aus dem GitHub-Ordner previews/ (Dateiname = Name ohne Sonderzeichen, klein)
  local key
  if name:lower():find('^stay') then
    key = norm(ac.getTrackID and ac.getTrackID() or '')
  else
    key = norm(name:gsub('%s+%-%s+%d+%s+cars?.*$', ''))
  end
  local img = key ~= '' and (BASE .. 'previews/' .. key .. '.jpg') or nil
  vote.choices[#vote.choices + 1] = { n = n, name = name, img = img }
  ac.log('[VoteUI] Karte', n, name, img or 'kein Bild')
  table.sort(vote.choices, function(a, b) return a.n < b.n end)
end

local function parseLine(line)
  local low = line:lower()
  -- Auswahl-Zeile, z.B. " /vt 3 - Kalahari" oder "3 - Kalahari"
  local n, name = line:match('/vt%s+(%d+)%s*[%-:%.%)]%s*(.+)$')
  if not n and collecting > 0 then
    n, name = line:match('^%s*(%d+)%s*[%-:%.%)]%s+(.+)$')
  end
  if n and vote then addChoice(n, name) collecting = 5 return end

  if low:find('already ongoing') then
    local v = vote or prevVote
    if v and not v.demo and #v.choices > 0 then
      vote = v
      vote.hidden = false
      vote.closeAt = nil
      if T - vote.started > VOTE_SECONDS then vote.started = T - VOTE_SECONDS + 30 end
    end
    return
  end

  -- Vote-Ende
  if vote and (low:find('vote ended') or low:find('voting ended') or low:find('won')
      or low:find('no votes') or low:find('cancel') or low:find('next track will be')
      or low:find('next preset')) then
    vote.closeAt = low:find('cancel') and T or T + 4
    return
  end

  -- Vote-Start
  if low:find('vote for next') or low:find('vote for the next') then
    vote = { choices = {}, started = T, my = nil }
    collecting = 5
    if n then addChoice(n, name) end
  end
end

local START_CMD = '/presetstartvote'
local REQUEST_MSG = 'VOTE REQUEST: please start a map vote (admins: /presetstartvote)'
local lastStart = -100
local lastRequest = -100
local function requestVote()
  if vote and not vote.closeAt and not vote.demo then vote.hidden = false return end
  if T - lastRequest < 60 then
    ac.setMessage('Vote Request', 'Bitte ' .. math.ceil(60 - (T - lastRequest)) .. ' s warten')
    return
  end
  lastRequest = T
  ac.sendChatMessage(REQUEST_MSG)
end
startVote = function()
  if vote and not vote.closeAt and not vote.demo then vote.hidden = false return end
  if T - lastStart < 10 then return end
  lastStart = T
  ac.sendChatMessage(START_CMD)
end

local function onChat(message, senderCarIndex)
  local msg = tostring(message)
  ac.log('[VoteUI] chat', senderCarIndex, msg)
  local mine = senderCarIndex == 0
  if mine and msg:lower():match('^%s*!vote%s*$') then startVote() return false end
  if mine and msg:find('!vtdemo', 1, true) then
    vote = { choices = {}, started = T, demo = true }
    for i, n in ipairs({ 'Stay on current track.', 'LD Matsuri Nagoya Shipyard', 'Flowpoint Valley', 'DCZSandStorm',
      'kb3k__silver_spine', 'Kunitomi Circuit', 'Kalahari', 'CG SEQUOIA PARK' }) do addChoice(i - 1, n) end
    ac.log('[VoteUI] demo, Karten:', #vote.choices)
    return false
  end
  for line in tostring(message):gmatch('[^\r\n]+') do parseLine(line) end
  return false
end

ac.onChatMessage(function(message, senderCarIndex, senderSessionID)
  local ok, err = pcall(onChat, message, senderCarIndex)
  if not ok then ac.warn('[VoteUI] chat error: ' .. tostring(err)) end
  return false
end)

-- ---------- Zeichnen ----------
local C_BG = rgbm(0.05, 0.05, 0.07, 0.92)
local C_CARD = rgbm(0.14, 0.14, 0.17, 1)
local C_HOVER = rgbm(1, 0.4, 0.75, 1)
local C_MINE = rgbm(0.3, 1, 0.6, 1)
local C_TEXT = rgbm(1, 1, 1, 1)
local C_DIM = rgbm(0.7, 0.7, 0.75, 1)

function script.update(dt)
  T = T + dt
  if collecting > 0 then collecting = collecting - dt end
  if vote then
    local now = T
    if (vote.closeAt and now > vote.closeAt) or now - vote.started > VOTE_SECONDS + 15 then
      prevVote = vote
      vote = nil
    end
  end
end

local drawLogged = false
local wasDown = false
local mouse, click = vec2(), false
local function inside(a, b) return mouse.x >= a.x and mouse.x <= b.x and mouse.y >= a.y and mouse.y <= b.y end

local function timeLeft()
  return math.max(0, math.floor(VOTE_SECONDS - (T - vote.started)))
end

local function choiceName(n)
  for _, c in ipairs(vote.choices) do if c.n == n then return c.name end end
  return tostring(n)
end

-- kleines Fenster, wenn die Liste geschlossen wurde
local function drawMini()
  local W = ac.getSim().windowWidth
  local text = 'MAP VOTE  ' .. timeLeft() .. ' s   -   ' ..
    (vote.my and ('Deine Wahl: ' .. vote.my .. '  ' .. choiceName(vote.my)) or 'noch nicht gevotet') .. '   -   Klick zum Oeffnen'
  local w = math.min(W - 40, 40 + #text * 8)
  local p1 = vec2(math.floor((W - w) / 2), 20)
  local p2 = p1 + vec2(w, 40)
  local hov = inside(p1, p2)
  ui.drawRectFilled(p1, p2, C_BG, 8)
  ui.drawRect(p1, p2, hov and C_HOVER or rgbm(1, 1, 1, 0.25), 8, nil, hov and 2 or 1)
  ui.dwriteDrawText(text, 15, p1 + vec2(20, 11), hov and C_HOVER or C_TEXT)
  if click and hov then vote.hidden = false end
end

local function drawVote()
  local sim = ac.getSim()
  local W, H = sim.windowWidth, sim.windowHeight
  local cols = math.min(5, #vote.choices)
  local rows = math.ceil(#vote.choices / cols)
  local cw, ch, gap = 230, 160, 12
  local head = 90
  local ww = cols * cw + (cols + 1) * gap
  local wh = head + rows * (ch + gap) + gap
  local o = vec2(math.floor((W - ww) / 2), math.floor(H * 0.10))

  ui.drawRectFilled(o, o + vec2(ww, wh), C_BG, 10)
  -- Logo (640x208) links oben
  ui.drawImage(LOGO, o + vec2(gap, 8), o + vec2(gap + 230, 8 + 75))
  ui.dwriteDrawText('MAP VOTE', 26, o + vec2(gap + 250, 28), C_TEXT)
  ui.dwriteDrawText(vote.closeAt and 'Vote beendet' or (timeLeft() .. ' s'), 20, o + vec2(ww - 130, 32), C_DIM)

  local x1, x2 = o + vec2(ww - 42, 26), o + vec2(ww - 10, 58)
  local xh = inside(x1, x2)
  ui.dwriteDrawText('X', 22, o + vec2(ww - 33, 30), xh and C_HOVER or C_DIM)
  if click and xh then vote.hidden = true return end

  for i, c in ipairs(vote.choices) do
    local col = (i - 1) % cols
    local row = math.floor((i - 1) / cols)
    local p1 = o + vec2(gap + col * (cw + gap), head + row * (ch + gap))
    local p2 = p1 + vec2(cw, ch)
    local hovered = inside(p1, p2)
    if click and hovered and not vote.closeAt then
      if not vote.demo then ac.sendChatMessage(CMD .. c.n) end
      vote.my = c.n
      vote.hidden = true   -- nach der Wahl automatisch verkleinern
    end

    ui.drawRectFilled(p1, p2, C_CARD, 8)
    local imgH = ch - 36
    if c.img then
      ui.drawImage(c.img, p1 + vec2(4, 4), vec2(p2.x - 4, p1.y + imgH))
    else
      ui.dwriteDrawText('kein Bild', 14, p1 + vec2(cw / 2 - 30, imgH / 2), C_DIM)
    end
    local label = c.n .. '  ' .. c.name
    if #label > 30 then label = label:sub(1, 29) .. '...' end
    ui.dwriteDrawText(label, 14, vec2(p1.x + 8, p1.y + imgH + 8), C_TEXT)

    if vote.my == c.n then
      ui.drawRect(p1, p2, C_MINE, 8, nil, 3)
    elseif hovered then
      ui.drawRect(p1, p2, C_HOVER, 8, nil, 2)
    end
  end
end

-- verschiebbarer Button "VOTE STARTEN" (Position wird gespeichert)
local store = nil
pcall(function() store = ac.storage({ bx = -1, by = -1 }) end)
local btn = { pos = nil, drag = false, grab = vec2(), downAt = nil }
local BW, BH = 104, 24

local function drawButton()
  local sim = ac.getSim()
  if not btn.pos then
    if store and store.bx >= 0 then btn.pos = vec2(store.bx, store.by)
    else btn.pos = vec2(8, math.floor(sim.windowHeight * 0.58)) end
  end
  local p1, p2 = btn.pos, btn.pos + vec2(BW, BH)
  local hov = inside(p1, p2)
  local down = ui.mouseDown(ui.MouseButton.Left)

  if click and hov then btn.downAt = vec2(mouse.x, mouse.y) btn.grab = mouse - btn.pos end
  if btn.downAt and down then
    if not btn.drag and (mouse - btn.downAt):length() > 4 then btn.drag = true end
    if btn.drag then
      btn.pos = vec2(math.max(0, math.min(sim.windowWidth - BW, mouse.x - btn.grab.x)),
                     math.max(0, math.min(sim.windowHeight - BH, mouse.y - btn.grab.y)))
    end
  elseif btn.downAt and not down then
    if btn.drag then
      if store then store.bx, store.by = btn.pos.x, btn.pos.y end
    elseif hov then
      requestVote()
    end
    btn.downAt, btn.drag = nil, false
  end

  p1, p2 = btn.pos, btn.pos + vec2(BW, BH)
  local open = vote and not vote.closeAt and not vote.demo
  ui.drawRectFilled(p1, p2, C_BG, 6)
  ui.drawRect(p1, p2, (hov or btn.drag) and C_HOVER or rgbm(1, 1, 1, 0.3), 8, nil, (hov or btn.drag) and 2 or 1)
  ui.dwriteDrawText(open and 'OPEN VOTE' or 'VOTE REQUEST', 12, p1 + vec2(open and 20 or 11, 5),
    (hov or btn.drag) and C_HOVER or C_TEXT)
end

function script.drawUI()
  if not drawLogged then drawLogged = true ac.log('[VoteUI] drawUI aktiv') end
  mouse = ui.mousePos()
  local down = ui.mouseDown(ui.MouseButton.Left)
  click = down and not wasDown
  wasDown = down
  local okB, errB = pcall(drawButton)
  if not okB and errB ~= lastErr then lastErr = errB ac.warn('[VoteUI] button: ' .. tostring(errB)) end
  if btn.drag then click = false end
  if not vote or #vote.choices == 0 then return end
  local ok, err = pcall(function()
    if vote.hidden then
      if not vote.closeAt then drawMini() end
    else
      drawVote()
    end
  end)
  if not ok and err ~= lastErr then
    lastErr = err
    ac.warn('[VoteUI] ' .. tostring(err))
    ac.setMessage('Vote UI Fehler', tostring(err))
  end
end
