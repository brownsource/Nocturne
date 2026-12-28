--=====================================================================
--  Nocturne.lua
--  Shared script for Nocturne Cloud Forecast and Nocturne Launcher.
--  Each skin sets a Role variable ("Viewer" or "Launcher") so the script
--  knows which meters to fill in.
--
--  HOW IT WORKS
--  1. Every 30 seconds Check() looks at the shared cache file
--     (@Resources\forecast.cache). If another Nocturne skin has written
--     newer data, this skin redraws with it.
--  2. If the cache is missing, older than UpdateMinutes, or was made for
--     a different location, Fetch() switches on the WebParser measure
--     (MeasureSite) to download the Clear Outside page once.
--  3. When the page arrives, Parse() turns it into plain data, saves it
--     to the cache and redraws. A lock file stops two skins fetching at
--     the same time, and makes the skins wait 10 minutes after an error.
--
--  WHERE THE DATA COMES FROM
--  clearoutside.com, requested with ?view=midday so each day block runs
--  from 12:00 to 11:00 the next morning (one block = one night).
--  The page is read as plain text, so small layout changes on the site
--  are less likely to break it.
--
--  The parsing functions (top half) make no Rainmeter calls, so they can
--  be tested outside Rainmeter with any Lua 5.1 interpreter.
--
--  Note: Rainmeter passes strings between Lua and skins in a way that
--  can lose non-ASCII characters, so this file sticks to plain ASCII.
--=====================================================================

local DAYS = { Monday='Mon', Tuesday='Tue', Wednesday='Wed', Thursday='Thu',
               Friday='Fri', Saturday='Sat', Sunday='Sun' }

-- Moon phase names as Clear Outside writes them
local PHASES = { 'Waxing Crescent', 'First Quarter', 'Waxing Gibbous', 'Full Moon',
                 'Waning Gibbous', 'Last Quarter', 'Third Quarter', 'Waning Crescent',
                 'New Moon' }
-- The night strip shows these hours, left to right (one square each)
local NIGHT_HOURS = { 18, 19, 20, 21, 22, 23, 0, 1, 2, 3, 4, 5 }
-- Number of days shown (today + 6)
local ROWS = 7
-- Line break used in tooltips
local NL = '\r\n'

---------------------------------------------------------------------
-- Pure parsing (no Rainmeter calls, so it can be tested on its own)
---------------------------------------------------------------------

-- Turns the page's HTML into one long line of plain text: removes scripts,
-- styles and tags, decodes a few common entities, and squashes whitespace.
-- withTitles = true also keeps each tag's title="..." text (used only if
-- the hourly ratings are not found in the page's visible text).
local function toText(html, withTitles)
  local t = html
  t = t:gsub('<[Ss][Cc][Rr][Ii][Pp][Tt].-</[Ss][Cc][Rr][Ii][Pp][Tt]>', ' ')
  t = t:gsub('<[Ss][Tt][Yy][Ll][Ee].-</[Ss][Tt][Yy][Ll][Ee]>', ' ')
  if withTitles then
    t = t:gsub('<[^>]-title="([^"]*)"[^>]*>', ' %1 ')
  end
  t = t:gsub('<[^>]*>', ' ')
  t = t:gsub('&nbsp;', ' '):gsub('&#160;', ' '):gsub('&amp;', '&')
  t = t:gsub('%s+', ' ')
  return t
end

-- Converts "HH:MM" to minutes after 12:00 noon, so one night runs from
-- 0 to 1440 without wrapping round midnight. Returns nil for bad input.
local function nightMinutes(hhmm)
  if not hhmm then return nil end
  local h, m = hhmm:match('(%d%d?):(%d%d)')
  if not h then return nil end
  return ((tonumber(h) - 12) % 24) * 60 + tonumber(m)
end

-- Splits the page text into one block per day. A block starts at a day
-- heading such as "Monday 7" and runs up to the next heading.
local function findDayBlocks(text)
  local blocks, pos = {}, 1
  while true do
    local s, e, name, num = text:find('(%a+day) (%d%d?)%f[%D]', pos)
    if not s then break end
    if DAYS[name] then
      local last = blocks[#blocks]
      -- ignore a repeat of the same day header inside one block
      if not (last and last.name == name and last.num == num) then
        blocks[#blocks + 1] = { name = name, num = num, s = s }
      end
    end
    pos = e + 1
  end
  for i, b in ipairs(blocks) do
    b.e = blocks[i + 1] and (blocks[i + 1].s - 1) or #text
    b.text = text:sub(b.s, b.e)
  end
  return blocks
end

-- Reads the hourly "Total Clouds" row of one day block.
-- Returns a list of up to 24 percentages, starting at 12:00.
-- Hours shown as "-" on the site come back as nil.
local function parseClouds(block)
  local _, e = block:find('Total Clouds %(%% Sky Obscured%)')
  if not e then return {} end
  local stop = block:find('Low Clouds', e) or (e + 400)
  local vals = {}
  for tok in block:sub(e + 1, stop - 1):gmatch('%S+') do
    vals[#vals + 1] = tonumber(tok) -- '-' becomes nil
    if #vals >= 24 then break end
  end
  return vals
end

-- Reads Clear Outside's own rating for each hour of one day block.
-- The site rates every hour "Good", "OK" or "Bad" (shown on the site
-- as green, amber and red), weighing more than cloud cover alone.
-- The ratings sit in the hour row, before the "Total Clouds" row.
-- Returns up to 24 letters ('G', 'O', 'B') starting at 12:00, or an
-- empty list if the page no longer shows them.
local RATING = { Good = 'G', OK = 'O', Bad = 'B' }
local function parseRatings(block)
  local stop = block:find('Total Clouds', 1, true) or #block
  local out = {}
  for w in block:sub(1, stop):gmatch('%f[%w](%a+)%f[%W]') do
    if RATING[w] then
      out[#out + 1] = RATING[w]
      if #out >= 24 then break end
    end
  end
  return out
end

-- Reads everything the skins need from one day block:
-- sun, moon and darkness times, moon phase, and the night's cloud strip.
-- clearMax is the cloud % at or below which an hour counts as clear.
local function parseDay(b, clearMax)
  local t = b.text
  local d = { day = DAYS[b.name] .. ' ' .. b.num, dayLong = b.name .. ' ' .. b.num }

  d.rise, d.set = t:match('Sun %- Rise: ?(%d%d:%d%d),? ?Set: ?(%d%d:%d%d)')
  d.moonRise, d.moonSet = t:match('Moon %- Rise: ?(%d%d:%d%d),? ?Set: ?(%d%d:%d%d)')
  d.civS, d.civE = t:match('Civil Dark: ?(%d%d:%d%d) ?%- ?(%d%d:%d%d)')
  d.nauS, d.nauE = t:match('Nautical Dark: ?(%d%d:%d%d) ?%- ?(%d%d:%d%d)')
  d.astS, d.astE = t:match('Astro Dark: ?(%d%d:%d%d) ?%- ?(%d%d:%d%d)')

  -- moon phase: earliest phase name in the block, then the % after it
  local best
  for _, p in ipairs(PHASES) do
    local s = t:find(p, 1, true)
    if s and (not best or s < best.s) then best = { s = s, name = p } end
  end
  if best then
    d.phase = best.name
    d.illum = t:match('(%d+)%%', best.s)
  end

  -- The "dark window" used for the clear-hours count: astronomical
  -- darkness if there is any; in midsummer there may be none, so fall
  -- back to nautical darkness, then to sunset-sunrise.
  local winS, winE, winName = d.astS, d.astE, 'astronomical darkness'
  if not winS then winS, winE, winName = d.nauS, d.nauE, 'nautical darkness' end
  if not winS then winS, winE, winName = d.set, d.rise, 'sunset to sunrise' end
  d.winName = winName
  local sm, em = nightMinutes(winS), nightMinutes(winE)

  -- Build the 12 strip squares. A square counts as dark if at least
  -- 30 minutes of its hour fall inside the dark window.
  local clouds = parseClouds(t)
  local ratings = parseRatings(t)
  d.hasRatings = #ratings > 0
  -- keep all 24 hourly values (from 12:00) for Nocturne Sky Map
  d.allClouds, d.allRatings = {}, {}
  for i = 1, 24 do d.allClouds[i] = clouds[i]; d.allRatings[i] = ratings[i] end
  d.cells, d.clearHours, d.okHours, d.darkHours = {}, 0, 0, 0
  local sum, n = 0, 0
  for i, h in ipairs(NIGHT_HOURS) do
    local idx = ((h - 12) % 24) + 1           -- position within the 12:00-start block
    local c = clouds[idx]
    local m0 = (idx - 1) * 60
    local dark = false
    if sm and em then
      local overlap = math.min(m0 + 60, em) - math.max(m0, sm)
      dark = overlap >= 30
    end
    local r = ratings[idx]
    d.cells[i] = { hour = h, cloud = c, dark = dark, rating = r }
    if dark and c then
      d.darkHours = d.darkHours + 1
      sum, n = sum + c, n + 1
    end
    -- "Clear" hours: rated Good by Clear Outside (or, if the page shows
    -- no ratings, cloud at or below ClearMax)
    if dark then
      if d.hasRatings then
        if r == 'G' then d.clearHours = d.clearHours + 1
        elseif r == 'O' then d.okHours = d.okHours + 1 end
      elseif c and c <= clearMax then
        d.clearHours = d.clearHours + 1
      end
    end
  end
  d.avgCloud = n > 0 and math.floor(sum / n + 0.5) or nil
  d.hasData = n > 0 or d.hasRatings
  return d
end

-- Main parser: page HTML in, table out.
-- out.place = location name; out[1]..out[7] = one table per day.
-- Global (not local) so a test harness can call it directly.
local function parseText(text, clearMax)
  local out = { place = text:match('Forecast for ([^,%(]+)') }
  if out.place then out.place = out.place:gsub('%s+$', '') end
  for i, b in ipairs(findDayBlocks(text)) do
    if i > ROWS then break end
    out[i] = parseDay(b, clearMax)
  end
  return out
end

local function anyRatings(out)
  for i = 1, ROWS do if out[i] and out[i].hasRatings then return true end end
  return false
end

function ParseForecast(html, clearMax)
  local out = parseText(toText(html or ''), clearMax)
  -- If the hourly ratings are not in the visible text, look for them in
  -- tooltips (title attributes) before falling back to cloud %.
  if not anyRatings(out) then
    local alt = parseText(toText(html or '', true), clearMax)
    if anyRatings(alt) then return alt end
  end
  return out
end


---------------------------------------------------------------------
-- Rainmeter side
---------------------------------------------------------------------

-- Draws the moon as a shape: dark disc + lit area whose terminator is an
-- elliptical arc. Northern-hemisphere view (waxing = right side lit).
local function moonPath(phase, illum, r)
  local f = (tonumber(illum) or 0) / 100
  if f <= 0.01 then return nil end
  local cx, top, bot = r + 1, 1, 2 * r + 1
  if f >= 0.99 then
    return string.format('%g,%g | ArcTo %g,%g,%g,%g,0,0,0 | ArcTo %g,%g,%g,%g,0,0,0 | ClosePath 1',
      cx, top, cx, bot, r, r, cx, top, r, r)
  end
  local waxing = phase and (phase:find('Waxing') or phase:find('First')) and true or false
  if phase == 'Full Moon' then waxing = true end
  local rx = math.max(math.abs(1 - 2 * f) * r, 0.01)
  local limb, term
  if waxing then
    limb = 0                          -- top -> right limb -> bottom (clockwise)
    term = (f < 0.5) and 1 or 0       -- crescent bulges right, gibbous left
  else
    limb = 1                          -- top -> left limb -> bottom (anticlockwise)
    term = (f < 0.5) and 0 or 1
  end
  if rx < 0.5 then  -- quarter moon: straight terminator
    return string.format('%g,%g | ArcTo %g,%g,%g,%g,0,%d,0 | LineTo %g,%g | ClosePath 1',
      cx, top, cx, bot, r, r, limb, cx, top)
  end
  return string.format('%g,%g | ArcTo %g,%g,%g,%g,0,%d,0 | ArcTo %g,%g,%g,%g,0,%d,0 | ClosePath 1',
    cx, top, cx, bot, r, r, limb, cx, top, rx, r, term)
end


-- Which skin we are in, and where the shared files live
local ROLE, CACHE, LOCK
-- lastSeen: fetch time of the data currently drawn
-- tick:     counts updates so Check() runs every 30 seconds
-- fetching: true while a download is in progress
local lastSeen, tick, fetching = nil, 0, false
-- Order of the fields stored for each day in the cache file
local FIELDS = { 'day', 'dayLong', 'rise', 'set', 'astS', 'astE', 'civS', 'civE', 'nauS', 'nauE',
                 'moonRise', 'moonSet', 'phase', 'illum', 'clearHours', 'avgCloud', 'winName' }

-- Reads a skin variable, returning default if it is missing or empty
local function var(name, default)
  local v = SKIN:GetVariable(name)
  if v == nil or v == '' then return default end
  return v
end

-- Shorthand for changing one option of one meter
local function set(meter, opt, val) SKIN:Bang('!SetOption', meter, opt, val) end

-- A fingerprint of the settings that change the forecast. If it differs
-- from the one stored in the cache, the cache is out of date.
local function settingsKey()
  -- "v3" = cache format with Clear Outside's hourly ratings; changing it forces a refetch
  return 'v3,' .. var('Lat', '') .. ',' .. var('Lon', '') .. ',' .. var('ClearMax', '25')
end

-- Splits a string on a separator, keeping empty fields
local function split(s, sep)
  local out, pos = {}, 1
  while true do
    local i = s:find(sep, pos, true)
    if not i then out[#out + 1] = s:sub(pos); break end
    out[#out + 1] = s:sub(pos, i - 1)
    pos = i + #sep
  end
  return out
end

-- The lock file holds a time (seconds since 1970). Until that time,
-- no Nocturne skin starts a new download.
local function readLock()
  local f = io.open(LOCK, 'r'); if not f then return nil end
  local v = tonumber(f:read('*l') or ''); f:close(); return v
end

local function writeLock(untilTime)
  local f = io.open(LOCK, 'w'); if f then f:write(tostring(untilTime)); f:close() end
end

-- Saves parsed data as a small text file: one "key=value" line for the
-- fetch time, settings key and place, then one tab-separated line per day.
local function writeCache(data)
  local f = io.open(CACHE, 'w'); if not f then return false end
  f:write('fetched=', tostring(data.fetched), '\n')
  f:write('key=', data.key, '\n')
  f:write('place=', data.place or '', '\n')
  for i = 1, ROWS do
    local d = data[i]
    if d then
      local parts = {}
      for _, k in ipairs(FIELDS) do parts[#parts + 1] = d[k] ~= nil and tostring(d[k]) or '' end
      local cells = {}
      for _, c in ipairs(d.cells) do
        cells[#cells + 1] = (c.cloud and tostring(c.cloud) or '') .. ':' .. (c.dark and '1' or '0') .. ':' .. (c.rating or '')
      end
      parts[#parts + 1] = table.concat(cells, ';')
      parts[#parts + 1] = d.hasData and '1' or '0'
      -- field 20: all 24 hourly cloud values from 12:00 (read by SkyMap.lua)
      local all = {}
      for i = 1, 24 do all[i] = (d.allClouds and d.allClouds[i]) and tostring(d.allClouds[i]) or '' end
      parts[#parts + 1] = table.concat(all, ',')
      -- field 21: Clear Outside's 24 hourly ratings from 12:00 (G/O/B, - = none)
      local rt = {}
      for i = 1, 24 do rt[i] = (d.allRatings and d.allRatings[i]) or '-' end
      parts[#parts + 1] = table.concat(rt)
      -- field 22: hours rated OK during darkness
      parts[#parts + 1] = tostring(d.okHours or 0)
      f:write('day', i, '=', table.concat(parts, '\t'), '\n')
    end
  end
  f:close()
  return true
end

-- Reads the cache file back into the same shape ParseForecast returns.
-- Returns nil if there is no usable cache.
local function readCache()
  local f = io.open(CACHE, 'r'); if not f then return nil end
  local data = {}
  for line in f:lines() do
    local k, v = line:match('^(%w+)=(.*)$')
    if k == 'fetched' then data.fetched = tonumber(v)
    elseif k == 'key' then data.key = v
    elseif k == 'place' then data.place = (v ~= '' and v or nil)
    elseif k and k:match('^day%d$') then
      local p = split(v, '\t')
      local d = {}
      for j, key in ipairs(FIELDS) do d[key] = (p[j] ~= nil and p[j] ~= '') and p[j] or nil end
      d.clearHours = tonumber(d.clearHours) or 0
      d.avgCloud = tonumber(d.avgCloud)
      d.cells = {}
      for cell in (p[#FIELDS + 1] or ''):gmatch('[^;]+') do
        local c, dk, r = cell:match('^(%d*):(%d):?(%a?)$')
        d.cells[#d.cells + 1] = { cloud = tonumber(c), dark = (dk == '1'), rating = (r ~= '' and r or nil) }
      end
      d.hasData = (p[#FIELDS + 2] == '1')
      d.hasRatings = (p[#FIELDS + 4] or ''):find('[GOB]') ~= nil
      d.okHours = tonumber(p[#FIELDS + 5] or '') or 0
      data[tonumber(k:sub(4))] = d
    end
  end
  f:close()
  if not data.fetched then return nil end
  return data
end

-- Returns just the "r,g,b" part of a colour variable (drops any alpha)
local function rgbVar(name)
  local s = var(name, '255,255,255')
  local r, g, b = s:match('(%d+)%s*,%s*(%d+)%s*,%s*(%d+)')
  return (r or 255) .. ',' .. (g or 255) .. ',' .. (b or 255)
end

-- Colour for one strip square, matching Clear Outside's own traffic
-- lights: Good = green, OK = amber, Bad = red. If the page shows no
-- ratings, fall back to cloud %: <= ClearMax green, <= PartlyMax amber.
-- Grey = no data. Squares outside the dark window are drawn faded.
local RATING_COLOUR = { G = 'ColorClear', O = 'ColorPartly', B = 'ColorCloudy' }
local function cellColor(cell, clearMax, partMax)
  local name
  local c, dark = cell.cloud, cell.dark
  if cell.rating and RATING_COLOUR[cell.rating] then name = RATING_COLOUR[cell.rating]
  elseif not c then return var('ColorNoData', '255,255,255,35')
  elseif c <= clearMax then name = 'ColorClear'
  elseif c <= partMax then name = 'ColorPartly'
  else name = 'ColorCloudy' end
  return rgbVar(name) .. ',' .. (dark and 255 or (tonumber(var('NotDarkAlpha', '70')) or 70))
end

-- Which colour variable sums up a night (the Launcher dot and the CLEAR
-- column): 3+ Good dark hours = green; at least one Good or OK dark
-- hour = amber; none = red; no data = grey.
local function hintVar(d)
  if not d or not d.hasData then return 'ColorNoData' end
  if d.clearHours >= 3 then return 'ColorClear' end
  if d.clearHours + (d.okHours or 0) >= 1 then return 'ColorPartly' end
  return 'ColorCloudy'
end

-- Location name: LocationName from Settings.inc if set, otherwise the
-- name Clear Outside gives, otherwise the coordinates.
local function placeName(data)
  return var('LocationName', nil) or (data and data.place) or (var('Lat', '?') .. ', ' .. var('Lon', '?'))
end

-- "Updated 08:15", or "Updated Mon 22:15" if the data is from another day
local function updatedText(data)
  if not data or not data.fetched then return 'Loading...' end
  if os.date('%Y%m%d', data.fetched) == os.date('%Y%m%d') then
    return 'Updated ' .. os.date('%H:%M', data.fetched)
  end
  return 'Updated ' .. os.date('%a %H:%M', data.fetched)
end

-- Draws (or clears) the lit part of a moon meter
local function drawMoon(meter, d)
  local r = tonumber(var('MoonR', '7')) or 7
  local path = d and moonPath(d.phase, d.illum, r)
  if path then
    set(meter, 'MoonLit', path)
    set(meter, 'Shape2', 'Path MoonLit | Fill Color ' .. var('ColorMoonLit', '235,240,245,235') .. ' | StrokeWidth 0')
  else
    set(meter, 'Shape2', 'Rectangle 0,0,0,0 | StrokeWidth 0')
  end
end

-- Multi-line tooltip text with all the details for one night
local function nightTip(d)
  local clearMax = var('ClearMax', '25')
  return d.dayLong ..
    NL .. 'Sun ' .. (d.rise or '?') .. ' - ' .. (d.set or '?') ..
    NL .. 'Civil dark ' .. (d.civS and (d.civS .. '-' .. (d.civE or '?')) or 'none') ..
    NL .. 'Nautical dark ' .. (d.nauS and (d.nauS .. '-' .. (d.nauE or '?')) or 'none') ..
    NL .. 'Astro dark ' .. (d.astS and (d.astS .. '-' .. (d.astE or '?')) or 'none') ..
    NL .. 'Moon ' .. (d.phase or '?') .. ' ' .. (d.illum or '?') .. '%, rise ' ..
    (d.moonRise or '?') .. ' set ' .. (d.moonSet or '?') ..
    NL .. 'Avg cloud in ' .. (d.winName or 'darkness') .. ': ' .. (d.avgCloud and (d.avgCloud .. '%') or 'n/a') ..
    NL .. (d.hasRatings and
      ('Clear Outside rating in ' .. (d.winName or 'darkness') .. ': ' .. d.clearHours .. 'h Good, ' .. (d.okHours or 0) .. 'h OK') or
      ('Clear hours (cloud <= ' .. clearMax .. '%): ' .. d.clearHours))
end

---------------------------------------------------------------------
-- Rendering
---------------------------------------------------------------------

-- Fills in the Cloud Forecast skin: header, then each of the 7 rows.
-- data may be nil (nothing downloaded yet): row 1 then says "Loading...".
local function renderViewer(data)
  local clearMax = tonumber(var('ClearMax', '25')) or 25
  local partMax = tonumber(var('PartlyMax', '60')) or 60
  local cellW = tonumber(var('CellW', '8')) or 8
  local cellGap = tonumber(var('CellGap', '2')) or 2
  local cellH = tonumber(var('CellH', '13')) or 13

  set('MeterPlace', 'Text', placeName(data))
  set('MeterUpdated', 'Text', updatedText(data))

  for i = 1, ROWS do
    local d = data and data[i]
    local row = tostring(i)
    if d then
      set('MeterDay' .. row, 'Text', d.day or '')
      set('MeterRise' .. row, 'Text', d.rise or '--:--')
      set('MeterSet' .. row, 'Text', d.set or '--:--')
      set('MeterDark' .. row, 'Text', d.astS and (d.astS .. '-' .. (d.astE or '?')) or 'none')
      drawMoon('MeterMoon' .. row, d)
      set('MeterMoon' .. row, 'ToolTipText', (d.phase or '?') .. ', ' .. (d.illum or '?') .. '% lit')
      set('MeterIllum' .. row, 'Text', d.illum and (d.illum .. '%') or '')
      for k, cell in ipairs(d.cells) do
        set('MeterStrip' .. row, (k == 1) and 'Shape' or ('Shape' .. k), string.format(
          'Rectangle %d,0,%d,%d,2 | Fill Color %s | StrokeWidth 0',
          (k - 1) * (cellW + cellGap), cellW, cellH, cellColor(cell, clearMax, partMax)))
      end
      set('MeterHours' .. row, 'Text', d.hasData and (d.clearHours .. 'h') or '-')
      local hv = hintVar(d)
      set('MeterHours' .. row, 'FontColor', var(hv == 'ColorCloudy' and 'ColorDim' or (hv == 'ColorNoData' and 'ColorDim' or hv), '255,255,255'))
      set('MeterRowHit' .. row, 'ToolTipText', nightTip(d))
    else
      set('MeterDay' .. row, 'Text', (i == 1 and not data) and 'Loading...' or '')
    end
  end
end

-- Fills in the Launcher's "tonight" line: place, moon, colour hint, tooltip
local function renderLauncher(data)
  local d = data and data[1]
  set('MeterPlace', 'Text', placeName(data))
  drawMoon('MeterMoon', d)
  set('MeterHint', 'Shape', string.format('Ellipse 6,6,5 | Fill Color %s | StrokeWidth 0', var(hintVar(d), '255,255,255,35')))
  local tip
  if d then
    tip = 'Tonight at ' .. placeName(data) .. ': ' ..
      (d.hasData and (d.clearHours .. 'h Good' .. (d.hasRatings and (', ' .. (d.okHours or 0) .. 'h OK') or '') ..
        ', avg cloud ' .. (d.avgCloud and (d.avgCloud .. '%') or 'n/a')) or 'no cloud data') ..
      NL .. 'Astro dark ' .. (d.astS and (d.astS .. '-' .. (d.astE or '?')) or 'none') ..
      NL .. 'Moon ' .. (d.phase or '?') .. ', ' .. (d.illum or '?') .. '% lit' ..
      NL .. updatedText(data) ..
      NL .. NL .. 'Click to show or hide the 7-night forecast'
  else
    tip = 'Waiting for forecast...' .. NL .. 'Click to show or hide the 7-night forecast'
  end
  set('MeterNightHit', 'ToolTipText', tip)
end

-- Draws whichever skin we are in, then refreshes it
local function render(data)
  if ROLE == 'Launcher' then renderLauncher(data) else renderViewer(data) end
  SKIN:Bang('!UpdateMeter', '*')
  SKIN:Bang('!Redraw')
end

-- Shows a short message in the Cloud Forecast skin's update-time slot
-- (the Launcher has no room for messages, so it ignores them)
local function status(text)
  local m = (ROLE == 'Launcher') and nil or 'MeterUpdated'
  if m then set(m, 'Text', text); SKIN:Bang('!UpdateMeter', m); SKIN:Bang('!Redraw') end
end

---------------------------------------------------------------------
-- Fetch scheduling (shared cache + lock file)
---------------------------------------------------------------------

-- Starts a download unless one is running or the lock says wait.
-- force = true (from the right-click menu) ignores the lock.
-- Called by Check() and the "Refresh forecast now" menu item.
function Fetch(force)
  if fetching then return end
  local lk = readLock()
  if not force and lk and os.time() < lk then return end
  writeLock(os.time() + 120)          -- other Nocturne skins wait while we fetch
  fetching = true
  SKIN:Bang('!EnableMeasure', 'MeasureSite')
  SKIN:Bang('!CommandMeasure', 'MeasureSite', 'Update')
end

-- Redraws if the cache has newer data, and fetches if it is stale
function Check()
  local data = readCache()
  if data and data.fetched ~= lastSeen then
    lastSeen = data.fetched
    render(data)
  end
  local maxAge = (tonumber(var('UpdateMinutes', '60')) or 60) * 60
  if not data or data.key ~= settingsKey() or (os.time() - data.fetched) >= maxAge then
    Fetch(false)
  end
end

-- Rainmeter calls this once when the skin loads or refreshes
function Initialize()
  ROLE = var('Role', 'Viewer')
  local res = SKIN:ReplaceVariables('#@#')
  CACHE = res .. 'forecast.cache'
  LOCK = res .. 'forecast.lock'
  render(readCache())
  Check()
end

-- Rainmeter calls this every skin update (once a second)
function Update()
  tick = tick + 1
  if tick >= 30 then tick = 0; Check() end
  return 0
end

-- Called by MeasureSite's FinishAction when the page has downloaded
function Parse()
  fetching = false
  SKIN:Bang('!DisableMeasure', 'MeasureSite')
  local html = SKIN:GetMeasure('MeasureSite'):GetStringValue()
  local data = ParseForecast(html, tonumber(var('ClearMax', '25')) or 25)
  if not data[1] then
    writeLock(os.time() + 600)
    status('No data - page layout may have changed')
    return
  end
  data.fetched = os.time()
  data.key = settingsKey()
  writeCache(data)
  os.remove(LOCK)
  local fresh = readCache() or data
  lastSeen = fresh.fetched
  render(fresh)
end

-- Called by MeasureSite when the download fails. Keeps showing any
-- cached data and waits 10 minutes before trying again.
function Offline()
  fetching = false
  SKIN:Bang('!DisableMeasure', 'MeasureSite')
  writeLock(os.time() + 600)          -- try again in 10 minutes
  local data = readCache()
  status(data and ('Offline - ' .. updatedText(data):lower()) or 'Offline - retrying in 10 min')
end
