--=====================================================================
--  SkyMap.lua
--  Draws Nocturne Sky Map: the all-sky map and its side panel.
--
--  HOW IT WORKS
--  - Everything is calculated on this PC (SkyMath.lua) from the date,
--    the chosen hour and the location in Settings.inc. No web requests.
--  - The only outside data is tonight's hourly cloud, read from the
--    cache that Nocturne Cloud Forecast / Launcher already download
--    (@Resources\forecast.cache). If that cache is missing, the cloud
--    row is shown grey.
--  - "Tonight" runs from 12:00 to 12:00 the next day. After midnight
--    the skin keeps showing the night that started the evening before.
--
--  WHEN IT REDRAWS
--  - On load, when a time button is clicked, when the night changes
--    (at 12:00), and when new cloud data arrives.
--  - Once a minute only the "now" line moves.
--
--  DRAWING
--  The dome is drawn with Rainmeter Shape meters whose options are
--  written here with !SetOption:
--    MeterMilkyWay  soft Milky Way bands, clipped to the dome
--    MeterSky       constellation lines, stars, deep-sky circles,
--                   planets and the Moon (Shape ... Shape<MAXSHAPES>)
--  Labels and hover tooltips are separate meters moved into place.
--
--  Text sent to Rainmeter from Lua must be plain ASCII (other
--  characters can be garbled), so the degree sign and dot are written
--  as #Deg# and #Dot#, which the skin turns into the real characters.
--=====================================================================

local SM, DATA
local MAXSHAPES = 340         -- shapes pre-declared in MeterSky
local MAXSTARLABELS = 20
local MAXPLANETLABELS = 8     -- 7 planets + Moon
local MAXHOVER = 50
local MAXCONSTLABELS = 25
local NL = '\r\n'

-- Planet colours (r,g,b) and drawing sizes
local PLANETS = {
  { 'mercury', 'Mercury', '217,208,192', 2.6 },
  { 'venus',   'Venus',   '255,246,208', 3.2 },
  { 'mars',    'Mars',    '255,138,92',  4.0 },
  { 'jupiter', 'Jupiter', '255,210,138', 4.0 },
  { 'saturn',  'Saturn',  '240,217,160', 4.0 },
  { 'uranus',  'Uranus',  '159,227,224', 2.6 },
  { 'neptune', 'Neptune', '143,176,255', 2.6 },
}

-- State
local selHour            -- hour currently shown (0-23)
-- Which names are shown (the four filter buttons). Saved in SkyMap.ini.
local show = {}
local FILTERS = {               -- key, skin variable, button number
  { 'const',   'ShowConstNames',   1 },
  { 'stars',   'ShowStarNames',    2 },
  { 'planets', 'ShowPlanetNames',  3 },
  { 'deep',    'ShowDeepSky',      4 },
}
local lastNightKey       -- which night was last drawn
local lastCacheTime      -- cache fetch time last drawn
local tick = 0
local win0, win1         -- Julian Days of the 16:00-08:00 chart window

---------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------

local function var(name, default)
  local v = SKIN:GetVariable(name)
  if v == nil or v == '' then return default end
  return v
end
local function num(name, default) return tonumber(var(name, '')) or default end
local function set(meter, opt, val) SKIN:Bang('!SetOption', meter, opt, val) end
local function shapeKey(i) return (i == 1) and 'Shape' or ('Shape' .. i) end

local function compass(az)
  local names = { 'N', 'NE', 'E', 'SE', 'S', 'SW', 'W', 'NW' }
  return names[math.floor(((az + 22.5) % 360) / 45) + 1]
end

-- Unix time for a local wall-clock time (os.time handles daylight saving)
local function localUnix(y, mo, d, h, mi)
  return os.time({ year = y, month = mo, day = d, hour = h, min = mi or 0, sec = 0 })
end

local function hhmm(jd)
  local t = (jd - 2440587.5) * 86400
  return os.date('%H:%M', math.floor(t + 0.5))
end

-- The date the current night started on (before 12:00 = yesterday)
local function nightDate()
  local now = os.time()
  local t = os.date('*t', now)
  if t.hour < 12 then t = os.date('*t', now - 86400) end
  return t.year, t.month, t.day
end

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

---------------------------------------------------------------------
-- Shared forecast cache (written by Nocturne.lua)
-- Day lines hold tab-separated fields; field 1 is the day ("Mon 7"),
-- field 20 is the full list of 24 hourly cloud values from 12:00 and
-- field 21 is Clear Outside's 24 hourly ratings (G = Good, O = OK,
-- B = Bad, - = none), also from 12:00.
---------------------------------------------------------------------

local function readCloudCache(dayNum)
  local f = io.open(SKIN:ReplaceVariables('#@#') .. 'forecast.cache', 'r')
  if not f then return nil, nil, nil end
  local fetched, place, clouds, ratings
  for line in f:lines() do
    local k, v = line:match('^(%w+)=(.*)$')
    if k == 'fetched' then fetched = tonumber(v)
    elseif k == 'place' and v ~= '' then place = v
    elseif k and k:match('^day%d$') then
      local p = split(v, '\t')
      local n = tonumber((p[1] or ''):match('(%d+)$'))
      if n == dayNum and p[20] and p[20] ~= '' then
        clouds = {}
        for i, c in ipairs(split(p[20], ',')) do clouds[i] = tonumber(c) end
        local rt = p[21] or ''
        if rt:find('[GOB]') then
          ratings = {}
          for i = 1, #rt do local ch = rt:sub(i, i); if ch ~= '-' then ratings[i] = ch end end
        end
      end
    end
  end
  f:close()
  return clouds, place, fetched, ratings
end

---------------------------------------------------------------------
-- Projection: altitude/azimuth -> x, y on the dome.
-- Zenith at the centre, horizon at radius R, north up, east left
-- (as when holding a planisphere overhead).
---------------------------------------------------------------------

local R, CX, CY            -- dome radius and centre, in skin pixels
local function project(alt, az)
  local r = R * (90 - alt) / 90
  local a = az * math.pi / 180
  return -r * math.sin(a), -r * math.cos(a)   -- relative to the centre
end

-- Clips the line (x1,y1)-(x2,y2) to the dome circle. Returns nil if it
-- lies completely outside. Coordinates are relative to the centre.
local function clipToCircle(x1, y1, x2, y2)
  local in1 = x1 * x1 + y1 * y1 <= R * R
  local in2 = x2 * x2 + y2 * y2 <= R * R
  if in1 and in2 then return x1, y1, x2, y2 end
  local dx, dy = x2 - x1, y2 - y1
  local a = dx * dx + dy * dy
  local b = 2 * (x1 * dx + y1 * dy)
  local c = x1 * x1 + y1 * y1 - R * R
  local disc = b * b - 4 * a * c
  if a == 0 or disc < 0 then return nil end
  local s = math.sqrt(disc)
  local t1, t2 = (-b - s) / (2 * a), (-b + s) / (2 * a)
  local ta, tb = math.max(0, t1), math.min(1, t2)
  if ta >= tb then return nil end
  return x1 + dx * ta, y1 + dy * ta, x1 + dx * tb, y1 + dy * tb
end

---------------------------------------------------------------------
-- Label placement: tries right, left, above and below an object and
-- takes the first spot that does not overlap a label already placed.
---------------------------------------------------------------------

local placed = {}
local function overlaps(x1, y1, x2, y2)
  for _, b in ipairs(placed) do
    if x1 < b[3] and x2 > b[1] and y1 < b[4] and y2 > b[2] then return true end
  end
  return false
end
-- x, y: object centre in skin pixels. Returns X, Y, StringAlign or nil.
local function placeLabel(x, y, text, charW, gap)
  local w, h = #text * charW, 12
  local tries = {
    { x + gap, y - 7, 'Left',   x + gap,         y - 7, x + gap + w,     y + 5 },
    { x - gap, y - 7, 'Right',  x - gap - w,     y - 7, x - gap,         y + 5 },
    { x, y - gap - 12, 'Center', x - w / 2, y - gap - 12, x + w / 2, y - gap },
    { x, y + gap - 2,  'Center', x - w / 2, y + gap - 2,  x + w / 2, y + gap + 10 },
  }
  for _, t in ipairs(tries) do
    local inside = (t[4] - CX) ^ 2 + (t[5] - CY) ^ 2 < R * R and (t[6] - CX) ^ 2 + (t[7] - CY) ^ 2 < R * R
    if inside and not overlaps(t[4], t[5], t[6], t[7]) then
      placed[#placed + 1] = { t[4], t[5], t[6], t[7] }
      return t[1], t[2], t[3]
    end
  end
  return nil
end
local function reserve(x, y, r) placed[#placed + 1] = { x - r, y - r, x + r, y + r } end
-- Constellation names: centred on their spot, nudged up/down/sideways if busy
local function placeCentred(x, y, text, charW)
  local w, h = #text * charW, 11
  for _, d in ipairs({ { 0, 0 }, { 0, -14 }, { 0, 14 }, { -30, 0 }, { 30, 0 } }) do
    local x1, y1 = x + d[1] - w / 2, y + d[2] - h / 2
    local x2, y2 = x1 + w, y1 + h
    local inside = (x1 - CX) ^ 2 + (y1 - CY) ^ 2 < R * R and (x2 - CX) ^ 2 + (y2 - CY) ^ 2 < R * R
    if inside and not overlaps(x1, y1, x2, y2) then
      placed[#placed + 1] = { x1, y1, x2, y2 }
      return x + d[1], y1
    end
  end
  return nil
end

---------------------------------------------------------------------
-- Drawing the dome
---------------------------------------------------------------------

-- Milky Way: five faint bands of galactic latitude (+/-15 to +/-2
-- degrees) stacked on top of each other, so the band is brightest along
-- its centre and fades towards the edges. Each band is a polygon
-- clipped to the dome with a Combine shape.
local function drawMilkyWay(jd, lat, lon)
  local off = R * 1.4                    -- meter origin is R*1.4 left/up of centre
  local function pt(l, b)
    local ra, dec = SM.GalacticToEq(l, b)
    ra, dec = SM.Precess(ra, dec, jd)
    local alt, az = SM.AltAz(ra, dec, jd, lat, lon)
    alt = math.max(alt, -35)            -- keep far-below-horizon points finite
    local x, y = project(alt, az)
    x = math.max(0, math.min(2 * off, x + off))
    y = math.max(0, math.min(2 * off, y + off))
    return x, y
  end
  -- start the walk round the galactic plane at its lowest point
  local lmin, amin = 0, 999
  for l = 0, 359, 5 do
    local ra, dec = SM.GalacticToEq(l, 0)
    local alt = SM.AltAz(ra, dec, jd, lat, lon)
    if alt < amin then amin, lmin = alt, l end
  end
  local bands = { { 15, 7 }, { 11, 7 }, { 8, 8 }, { 5, 8 }, { 2, 8 } }   -- half-width, opacity
  local i = 0
  for k, band in ipairs(bands) do
    local upper, lower = {}, {}
    for s = 0, 360, 3 do
      local l = (lmin + s) % 360
      local ra, dec = SM.GalacticToEq(l, 0)
      local alt = SM.AltAz(ra, dec, jd, lat, lon)
      if alt > -20 then
        local x1, y1 = pt(l, band[1]); upper[#upper + 1] = string.format('%.1f,%.1f', x1, y1)
        local x2, y2 = pt(l, -band[1]); table.insert(lower, 1, string.format('%.1f,%.1f', x2, y2))
      end
    end
    local pathName = 'Band' .. k
    if #upper >= 2 then
      local all = {}
      for _, p in ipairs(upper) do all[#all + 1] = p end
      for _, p in ipairs(lower) do all[#all + 1] = p end
      set('MeterMilkyWay', pathName, all[1] .. ' | LineTo ' .. table.concat(all, ' | LineTo ', 2) .. ' | ClosePath 1')
    else
      set('MeterMilkyWay', pathName, '0,0 | LineTo 0,0')
    end
    set('MeterMilkyWay', shapeKey(i + 1), string.format('Ellipse %.1f,%.1f,%.1f | StrokeWidth 0', off, off, R))
    set('MeterMilkyWay', shapeKey(i + 2), 'Path ' .. pathName .. ' | Fill Color 170,190,230,' .. band[2] .. ' | StrokeWidth 0')
    set('MeterMilkyWay', shapeKey(i + 3), 'Combine ' .. shapeKey(i + 2) .. ' | Intersect ' .. shapeKey(i + 1))
    i = i + 3
  end
end

-- Lit part of the Moon as a path, centred on (cx, cy) with radius r
local function moonLitPath(cx, cy, r, lit, waxing)
  if lit <= 0.01 then return nil end
  local top, bot = cy - r, cy + r
  if lit >= 0.99 then
    return string.format('%.1f,%.1f | ArcTo %.1f,%.1f,%.1f,%.1f,0,0,0 | ArcTo %.1f,%.1f,%.1f,%.1f,0,0,0 | ClosePath 1',
      cx, top, cx, bot, r, r, cx, top, r, r)
  end
  local rx = math.max(math.abs(1 - 2 * lit) * r, 0.01)
  local limb = waxing and 0 or 1
  local term
  if waxing then term = (lit < 0.5) and 1 or 0 else term = (lit < 0.5) and 0 or 1 end
  return string.format('%.1f,%.1f | ArcTo %.1f,%.1f,%.1f,%.1f,0,%d,0 | ArcTo %.1f,%.1f,%.1f,%.1f,0,%d,0 | ClosePath 1',
    cx, top, cx, bot, r, r, limb, cx, top, rx, r, term)
end

---------------------------------------------------------------------
-- Full redraw
---------------------------------------------------------------------

local function render()
  local lat, lon = num('Lat', 51.44), num('Lon', -2.69)
  R, CX, CY = num('DomeR', 250), num('DomeCX', 290), num('DomeCY', 320)
  local O = num('SkyMargin', 12)          -- MeterSky sits O pixels outside the dome box
  local function sx(x) return x + R + O end   -- centre-relative -> MeterSky coords
  local function sy(y) return y + R + O end

  -- Which night, and the moment to show
  local ny, nm, nd = nightDate()
  local base = localUnix(ny, nm, nd, 12, 0)          -- 12:00 on the night's first day
  local hoursAfterNoon = (selHour - 12) % 24
  local tShow = localUnix(ny, nm, nd, 12 + hoursAfterNoon, 0)
  local jd = SM.JulianDayFromUnix(tShow)
  local jdNoon = SM.JulianDayFromUnix(base)
  win0 = SM.JulianDayFromUnix(localUnix(ny, nm, nd, 16, 0))
  win1 = win0 + 16 / 24
  lastNightKey = string.format('%04d%02d%02d', ny, nm, nd)

  ---------------- Dome ----------------
  placed = {}
  drawMilkyWay(jd, lat, lon)

  local shapes = {}
  local function add(s) shapes[#shapes + 1] = s end
  local hovers = {}
  -- priority: 1 = planets and Moon, 2 = deep-sky objects, 3 = stars
  local function hover(x, y, text, prio) hovers[#hovers + 1] = { x, y, text, prio or 3, #hovers } end

  -- stars: positions for the chosen moment
  local pos = {}
  for _, s in ipairs(DATA.stars) do
    local ra, dec = SM.Precess(s[2] * 15, s[3], jd)
    local alt, az = SM.AltAz(ra, dec, jd, lat, lon)
    pos[s[1]] = { alt, az, s }
  end

  -- constellation lines (clipped at the horizon)
  for _, ln in ipairs(DATA.lines) do
    local a, b = pos[ln[1]], pos[ln[2]]
    if a and b and (a[1] > 0 or b[1] > 0) then
      local x1, y1 = project(a[1], a[2])
      local x2, y2 = project(b[1], b[2])
      local c1, d1, c2, d2 = clipToCircle(x1, y1, x2, y2)
      if c1 then
        add(string.format('Line %.1f,%.1f,%.1f,%.1f | StrokeWidth 1 | Stroke Color #ColorLines#', sx(c1), sy(d1), sx(c2), sy(d2)))
      end
    end
  end

  -- deep-sky objects: best 5 above 30 degrees (bright and high first,
  -- at most two of any one type)
  local cand = {}
  for _, o in ipairs(DATA.dso) do
    local ra, dec = SM.Precess(o[4] * 15, o[5], jd)
    local alt, az = SM.AltAz(ra, dec, jd, lat, lon)
    if alt >= 30 then cand[#cand + 1] = { score = o[6] - 0.03 * (alt - 30), o = o, alt = alt, az = az } end
  end
  table.sort(cand, function(p, q) return p.score < q.score end)
  local top, perType = {}, {}
  for _, c in ipairs(cand) do
    local t = c.o[3]
    if (perType[t] or 0) < 2 then
      top[#top + 1] = c; perType[t] = (perType[t] or 0) + 1
      if #top == 5 then break end
    end
  end
  for k, c in ipairs(top) do
    if not show.deep then break end
    local x, y = project(c.alt, c.az)
    add(string.format('Ellipse %.1f,%.1f,7 | Fill Color 0,0,0,0 | StrokeWidth 1.2 | Stroke Color #ColorDeepSky# | StrokeDashes 2,2', sx(x), sy(y)))
    set('MeterDsoNum' .. k, 'X', string.format('%.0f', CX + x + 8))
    set('MeterDsoNum' .. k, 'Y', string.format('%.0f', CY + y - 16))
    set('MeterDsoNum' .. k, 'Text', tostring(k))
    set('MeterDsoNum' .. k, 'Hidden', '0')
    placed[#placed + 1] = { CX + x + 7, CY + y - 16, CX + x + 16, CY + y - 4 }
    hover(CX + x, CY + y, k .. '. ' .. c.o[1] .. ' (' .. c.o[2] .. ')' .. NL .. c.o[3] .. ', magnitude ' .. c.o[6] ..
      NL .. compass(c.az) .. ', ' .. math.floor(c.alt + 0.5) .. '#Deg# up', 2)
  end
  for k = (show.deep and #top or 0) + 1, 5 do set('MeterDsoNum' .. k, 'Hidden', '1') end

  -- stars: glow for the brightest, then the star dots
  local labelN = 0
  local starLabels = {}
  for _, s in ipairs(DATA.stars) do
    local p = pos[s[1]]
    if p[1] > 0 then
      local x, y = project(p[1], p[2])
      local mag = s[4]
      if s[1]:find('^Pleiades') then
        for _, d in ipairs({ { -3, -1 }, { 0, -3 }, { 3, 0 }, { 1, 2 }, { -2, 2 }, { 4, -3 } }) do
          add(string.format('Ellipse %.1f,%.1f,1 | Fill Color 223,232,255 | StrokeWidth 0', sx(x + d[1]), sy(y + d[2])))
        end
      else
        if mag < 1 then
          add(string.format('Ellipse %.1f,%.1f,9 | Fill RadialGradient StarGlow | StrokeWidth 0', sx(x), sy(y)))
        end
        add(string.format('Ellipse %.1f,%.1f,%.1f | Fill Color 238,243,255 | StrokeWidth 0', sx(x), sy(y), math.max(1.0, 4.2 - 0.85 * mag)))
      end
      if s[5] and show.stars then starLabels[#starLabels + 1] = { CX + x, CY + y, (s[1]:gsub(' %(M45%)', '')) } end
      if mag < 2.5 then
        hover(CX + x, CY + y, s[1] .. NL .. 'Magnitude ' .. string.format('%.1f', mag) ..
          NL .. compass(p[2]) .. ', ' .. math.floor(p[1] + 0.5) .. '#Deg# up')
      end
    end
  end
  -- planets
  local up = {}
  local pl = 0
  local planetLabels = {}
  for _, P in ipairs(PLANETS) do
    local ra, dec = SM.PlanetRaDec(P[1], jd)
    local alt, az = SM.AltAz(ra, dec, jd, lat, lon)
    if alt > 0 then
      local x, y = project(alt, az)
      add(string.format('Ellipse %.1f,%.1f,9 | Fill Color 0,0,0,0 | StrokeWidth 1 | Stroke Color %s,130', sx(x), sy(y), P[3]))
      add(string.format('Ellipse %.1f,%.1f,%.1f | Fill Color %s | StrokeWidth 0', sx(x), sy(y), P[4], P[3]))
      up[#up + 1] = { P = P, alt = alt, az = az }
      reserve(CX + x, CY + y, 9)
      planetLabels[#planetLabels + 1] = { CX + x, CY + y, P[2], P[3] }
      hover(CX + x, CY + y, P[2] .. NL .. compass(az) .. ', ' .. math.floor(alt + 0.5) .. '#Deg# up', 1)
    end
  end

  -- Moon on the dome (drawn with its phase)
  local malt, maz, lit, waxing = SM.Moon(jd, lat, lon)
  if malt > 0 then
    local x, y = project(malt, maz)
    add(string.format('Ellipse %.1f,%.1f,7 | Fill Color 60,70,90 | StrokeWidth 1 | Stroke Color 235,240,245,120', sx(x), sy(y)))
    local path = moonLitPath(sx(x), sy(y), 7, lit, waxing)
    if path then
      set('MeterSky', 'MoonLit', path)
      add('Path MoonLit | Fill Color 235,240,245,235 | StrokeWidth 0')
    end
    reserve(CX + x, CY + y, 8)
    planetLabels[#planetLabels + 1] = { CX + x, CY + y, 'Moon', '235,240,245' }
    hover(CX + x, CY + y, 'Moon, ' .. math.floor(lit * 100 + 0.5) .. '% lit' .. NL .. compass(maz) .. ', ' .. math.floor(malt + 0.5) .. '#Deg# up', 1)
  end
  -- labels: planets and Moon first (most important), then constellation
  -- names, then star names
  if not show.planets then planetLabels = {} end
  for _, L in ipairs(planetLabels) do
    local X, Y, align = placeLabel(L[1], L[2], L[3], 7, 13)
    if X and pl < MAXPLANETLABELS then
      pl = pl + 1
      local m = 'MeterPlanetLabel' .. pl
      set(m, 'StringAlign', align); set(m, 'X', string.format('%.0f', X)); set(m, 'Y', string.format('%.0f', Y))
      set(m, 'Text', L[3]); set(m, 'FontColor', L[4]); set(m, 'Hidden', '0')
    end
  end
  for k = pl + 1, MAXPLANETLABELS do set('MeterPlanetLabel' .. k, 'Hidden', '1') end
  local cn = 0
  if show.const then
    for _, c in ipairs(DATA.constellations) do
      local ra, dec = SM.Precess(c[2] * 15, c[3], jd)
      local alt, az = SM.AltAz(ra, dec, jd, lat, lon)
      if alt > 4 and cn < MAXCONSTLABELS then
        local x, y = project(alt, az)
        local text = string.upper(c[1])
        local X, Y = placeCentred(CX + x, CY + y, text, 6)
        if X then
          cn = cn + 1
          local m = 'MeterConstLabel' .. cn
          set(m, 'X', string.format('%.0f', X)); set(m, 'Y', string.format('%.0f', Y))
          set(m, 'Text', text); set(m, 'Hidden', '0')
        end
      end
    end
  end
  for k = cn + 1, MAXCONSTLABELS do set('MeterConstLabel' .. k, 'Hidden', '1') end
  for _, L in ipairs(starLabels) do
    local X, Y, align = placeLabel(L[1], L[2], L[3], 6, 7)
    if X and labelN < MAXSTARLABELS then
      labelN = labelN + 1
      local m = 'MeterStarLabel' .. labelN
      set(m, 'StringAlign', align); set(m, 'X', string.format('%.0f', X)); set(m, 'Y', string.format('%.0f', Y))
      set(m, 'Text', L[3]); set(m, 'Hidden', '0')
    end
  end
  for k = labelN + 1, MAXSTARLABELS do set('MeterStarLabel' .. k, 'Hidden', '1') end

  -- write the shapes; blank out the rest
  for i = 1, MAXSHAPES do
    set('MeterSky', shapeKey(i), shapes[i] or 'Rectangle 0,0,0,0 | StrokeWidth 0')
  end

  -- hover spots: most important first, so they never run out
  table.sort(hovers, function(p, q) if p[4] ~= q[4] then return p[4] < q[4] end return p[5] < q[5] end)
  for i = 1, MAXHOVER do
    local h = hovers[i]
    local m = 'MeterHover' .. i
    if h then
      set(m, 'X', string.format('%.0f', h[1] - 8)); set(m, 'Y', string.format('%.0f', h[2] - 8))
      set(m, 'ToolTipText', h[3]); set(m, 'Hidden', '0')
    else
      set(m, 'Hidden', '1')
    end
  end

  ---------------- Side panel ----------------
  local clouds, place, fetched, ratings = readCloudCache(nd)
  lastCacheTime = fetched
  set('MeterPlace', 'Text', var('LocationName', nil) or place or (var('Lat', '?') .. ', ' .. var('Lon', '?')))
  set('MeterSkyTime', 'Text', 'Sky at ' .. string.format('%02d:00', selHour) .. ' #Dot# ' ..
    os.date('%a ', tShow) .. tonumber(os.date('%d', tShow)) .. os.date(' %b', tShow))

  -- darkness and Sun/Moon events over the 12:00-12:00 night
  local function sunAlt(j) local a = SM.Sun(j, lat, lon); return a end
  local function moonAlt(j) local a = SM.Moon(j, lat, lon); return a end
  local astro = SM.Crossings(sunAlt, -18, jdNoon, jdNoon + 1)
  local aStart, aEnd
  for _, c in ipairs(astro) do
    if not c.rising and not aStart then aStart = c.jd end
    if c.rising and aStart and not aEnd then aEnd = c.jd end
  end
  if aStart and aEnd then
    set('MeterDarkValue', 'Text', hhmm(aStart) .. ' - ' .. hhmm(aEnd))
  else
    set('MeterDarkValue', 'Text', 'None tonight')
  end

  local _, _, litNow = SM.Moon(jd, lat, lon)
  local mev = SM.Crossings(moonAlt, 0.125, jdNoon, jdNoon + 1)
  local parts = {}
  for _, c in ipairs(mev) do parts[#parts + 1] = (c.rising and 'rises ' or 'sets ') .. hhmm(c.jd) end
  local moonText = math.floor(litNow * 100 + 0.5) .. '% lit'
  if #parts > 0 then moonText = moonText .. ' #Dot# ' .. table.concat(parts, ', ')
  elseif moonAlt(jdNoon + 0.5) > 0 then moonText = moonText .. ' #Dot# up all night'
  else moonText = moonText .. ' #Dot# down all night' end
  set('MeterMoonValue', 'Text', moonText)

  local sev = SM.Crossings(sunAlt, -0.833, jdNoon, jdNoon + 1)
  local sset, srise
  for _, c in ipairs(sev) do
    if not c.rising and not sset then sset = c.jd end
    if c.rising and sset and not srise then srise = c.jd end
  end
  set('MeterRiseSet', 'Text', 'Sun sets ' .. (sset and hhmm(sset) or '-') .. ', rises ' .. (srise and hhmm(srise) or '-') ..
    '  #Dot#  Moon ' .. (#parts > 0 and table.concat(parts, ', ') or (moonAlt(jdNoon + 0.5) > 0 and 'up all night' or 'down all night')))

  -- Sun and Moon height chart (16:00-08:00), +/-70 degrees
  local W, H = num('PanelW', 336), num('ChartH', 70)
  local function curve(fn)
    local pts = {}
    for m = 0, 16 * 60, 10 do
      local a = math.max(-70, math.min(70, fn(win0 + m / 1440)))
      pts[#pts + 1] = string.format('%.1f,%.1f', W * m / 960, H / 2 - a / 70 * (H / 2))
    end
    return pts[1] .. ' | LineTo ' .. table.concat(pts, ' | LineTo ', 2)
  end
  set('MeterChart', 'SunPath', curve(sunAlt))
  set('MeterChart', 'MoonPath', curve(moonAlt))

  -- light bar: gradient from the Sun's altitude every 20 minutes
  local function lightColour(a)
    if a > 0 then return '93,125,163' elseif a > -6 then return '60,90,130'
    elseif a > -12 then return '38,64,106' elseif a > -18 then return '24,44,79' end
    return '10,23,48'
  end
  local stops = { '0' }
  for m = 0, 960, 20 do
    stops[#stops + 1] = lightColour(sunAlt(win0 + m / 1440)) .. ' ; ' .. string.format('%.3f', m / 960)
  end
  set('MeterBar', 'BarGradient', table.concat(stops, ' | '))

  -- cloud row: 16 hours, 16:00-07:00 (block positions 5-20 from 12:00).
  -- Coloured by Clear Outside's own hourly rating (Good / OK / Bad), as
  -- in the Cloud Forecast; cloud % is only used if there are no ratings.
  local cw = W / 16
  local clearMax, partMax = num('ClearMax', 25), num('PartlyMax', 60)
  local RC = { G = '#ColorClear#', O = '#ColorPartly#', B = '#ColorCloudy#' }
  for i = 1, 16 do
    local c = clouds and clouds[i + 4]
    local r = ratings and ratings[i + 4]
    local col
    if r and RC[r] then col = RC[r]
    elseif not c then col = '#ColorNoData#'
    elseif c <= clearMax then col = '#ColorClear#'
    elseif c <= partMax then col = '#ColorPartly#'
    else col = '#ColorCloudy#' end
    set('MeterClouds', shapeKey(i), string.format('Rectangle %.1f,0,%.1f,8,2 | Fill Color %s | StrokeWidth 0', (i - 1) * cw + 1, cw - 2, col))
  end
  set('MeterClouds', 'ToolTipText', clouds and (ratings and
    ('Clear Outside hourly rating, 16:00 to 08:00' .. NL .. 'Green = Good, amber = OK, red = Bad') or
    ('Hourly cloud from Clear Outside (16:00 to 08:00)' .. NL ..
    'Green <= ' .. clearMax .. '%, amber <= ' .. partMax .. '%, red above')) or
    'No cloud data yet: open Nocturne Cloud Forecast or Launcher to fetch it')

  -- planets list
  table.sort(up, function(p, q) return p.alt > q.alt end)
  for k = 1, 7 do
    local u = up[k]
    if u then
      set('MeterPlanetDot' .. k, 'Shape', 'Ellipse 4,4,4 | Fill Color ' .. u.P[3] .. ' | StrokeWidth 0')
      set('MeterPlanetDot' .. k, 'Hidden', '0')
      set('MeterPlanetName' .. k, 'Text', u.P[2])
      set('MeterPlanetPos' .. k, 'Text', compass(u.az) .. '  ' .. math.floor(u.alt + 0.5) .. '#Deg#')
    else
      set('MeterPlanetDot' .. k, 'Hidden', '1')
      set('MeterPlanetName' .. k, 'Text', (k == 1) and 'None above the horizon' or '')
      set('MeterPlanetPos' .. k, 'Text', '')
    end
  end

  -- deep-sky list
  for k = 1, 5 do
    local c = top[k]
    if c then
      set('MeterDsoIdx' .. k, 'Text', tostring(k))
      set('MeterDsoName' .. k, 'Text', c.o[1])
      set('MeterDsoSub' .. k, 'Text', c.o[2] .. ' #Dot# ' .. c.o[3] .. ' #Dot# mag ' .. c.o[6])
      set('MeterDsoPos' .. k, 'Text', compass(c.az) .. '  ' .. math.floor(c.alt + 0.5) .. '#Deg#')
    else
      set('MeterDsoIdx' .. k, 'Text', ''); set('MeterDsoName' .. k, 'Text', (k == 1) and 'None high enough' or '')
      set('MeterDsoSub' .. k, 'Text', ''); set('MeterDsoPos' .. k, 'Text', '')
    end
  end

  -- time buttons: highlight the chosen one
  local hours = { 18, 20, 22, 0, 2, 4 }
  for k, h in ipairs(hours) do
    local sel = (h == selHour)
    set('MeterBtn' .. k, 'Shape', 'Rectangle 0.5,0.5,#BtnW#,26,13 | Fill Color ' ..
      (sel and '#ColorBtnOn#' or '#ColorBtnOff#') .. ' | StrokeWidth 1 | Stroke Color ' .. (sel and '#ColorAccent#' or '#ColorLine#'))
    set('MeterBtnText' .. k, 'FontColor', sel and '#ColorText#' or '#ColorDim#')
    set('MeterBtnText' .. k, 'FontWeight', sel and '700' or '400')
  end

  -- name filter buttons: blue when on
  for _, f in ipairs(FILTERS) do
    local on = show[f[1]]
    set('MeterFilter' .. f[3], 'Shape', 'Rectangle 0.5,0.5,#FilterW#,24,12 | Fill Color ' ..
      (on and '#ColorBtnOn#' or '#ColorBtnOff#') .. ' | StrokeWidth 1 | Stroke Color ' .. (on and '#ColorAccent#' or '#ColorLine#'))
    set('MeterFilterText' .. f[3], 'FontColor', on and '#ColorText#' or '#ColorDim#')
  end

  SKIN:Bang('!UpdateMeter', '*')
  SKIN:Bang('!Redraw')
end

-- Moves the "now" line on the chart, light bar and cloud row
local function updateNow()
  local jd = SM.JulianDayFromUnix(os.time())
  if win0 and jd >= win0 and jd <= win1 then
    local x = num('PanelW', 336) * (jd - win0) / (win1 - win0)
    set('MeterNow', 'Shape', string.format('Line %.1f,0,%.1f,#NowH# | StrokeWidth 2 | Stroke Color #ColorAccent#', x + 1, x + 1))
    set('MeterNow', 'Hidden', '0')
    set('MeterNowText', 'X', string.format('%.0f', num('PanelX', 600) + x))
    set('MeterNowText', 'Hidden', '0')
  else
    set('MeterNow', 'Hidden', '1'); set('MeterNowText', 'Hidden', '1')
  end
  SKIN:Bang('!UpdateMeter', 'MeterNow'); SKIN:Bang('!UpdateMeter', 'MeterNowText'); SKIN:Bang('!Redraw')
end

---------------------------------------------------------------------
-- Rainmeter entry points
---------------------------------------------------------------------

function Initialize()
  local res = SKIN:ReplaceVariables('#@#')
  SM = dofile(res .. 'SkyMath.lua')
  DATA = dofile(res .. 'SkyData.lua')
  selHour = math.floor(num('SkyHour', 22)) % 24
  for _, f in ipairs(FILTERS) do show[f[1]] = (var(f[2], '1') ~= '0') end
  render()
  updateNow()
end

-- Called once a minute (the skin's Update is 60 seconds)
function Update()
  tick = tick + 1
  local ny, nm, nd = nightDate()
  local key = string.format('%04d%02d%02d', ny, nm, nd)
  local _, _, fetched = readCloudCache(nd)
  if key ~= lastNightKey then
    selHour = math.floor(num('SkyHour', 22)) % 24     -- new night: back to the default hour
    render()
  elseif fetched ~= lastCacheTime then
    render()                                          -- new cloud data
  end
  updateNow()
  return 0
end

-- Called by the name filter buttons: turns a group of names on or off
-- and saves the choice in SkyMap.ini so it is kept next time.
function Toggle(key)
  for _, f in ipairs(FILTERS) do
    if f[1] == key then
      show[key] = not show[key]
      local v = show[key] and '1' or '0'
      SKIN:Bang('!SetVariable', f[2], v)
      SKIN:Bang('!WriteKeyValue', 'Variables', f[2], v, SKIN:ReplaceVariables('#CURRENTPATH##CURRENTFILE#'))
    end
  end
  render()
  updateNow()
end

-- Called by the time buttons
function SetHour(h)
  selHour = tonumber(h) % 24
  render()
  updateNow()
end
