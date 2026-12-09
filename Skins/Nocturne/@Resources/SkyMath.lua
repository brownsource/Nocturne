--=====================================================================
--  SkyMath.lua
--  Astronomy calculations for Nocturne Sky Map. Pure Lua 5.1: no
--  Rainmeter calls and no web requests, so it can be tested on its own.
--
--  Accuracy (checked against the astropy library, 2026-2030):
--    Sun, stars ........ about 0.01 degrees
--    planets ........... better than 0.1 degrees
--    Moon .............. about 0.2 degrees
--  That is far smaller than one pixel on the dome.
--
--  Methods:
--    planets: JPL "Keplerian elements for approximate positions of the
--             major planets" (E M Standish), valid 1800-2050
--    Moon:    low-precision series from the Astronomical Almanac
--    stars:   J2000 catalogue positions, precessed to the date
--
--  Angles are in degrees throughout. Azimuth is measured from north
--  through east. Times are Julian Days (UT).
--=====================================================================

local M = {}

local rad, deg = math.pi / 180, 180 / math.pi
local function sind(x) return math.sin(x * rad) end
local function cosd(x) return math.cos(x * rad) end
local function atan2d(y, x) return math.atan2(y, x) * deg end
local function norm(x) x = x % 360; if x < 0 then x = x + 360 end; return x end
M.norm = norm

-- Julian Day from Unix time (seconds since 1970, UTC)
function M.JulianDayFromUnix(t)
  return t / 86400 + 2440587.5
end

-- Local sidereal time (degrees) for a Julian Day and east longitude
local function lst(jd, lon)
  local T = (jd - 2451545.0) / 36525
  return norm(280.46061837 + 360.98564736629 * (jd - 2451545.0) + 0.000387933 * T * T + lon)
end

-- Right ascension / declination -> altitude / azimuth
function M.AltAz(ra, dec, jd, lat, lon)
  local H = lst(jd, lon) - ra
  local alt = math.asin(sind(lat) * sind(dec) + cosd(lat) * cosd(dec) * cosd(H)) * deg
  local az = atan2d(-cosd(dec) * sind(H), sind(dec) * cosd(lat) - cosd(dec) * sind(lat) * cosd(H))
  return alt, norm(az)
end

-- Precess a J2000 position to the given date (good to arcseconds for decades)
function M.Precess(ra, dec, jd)
  local T = (jd - 2451545.0) / 36525
  local zeta, z, theta = 0.6406161 * T, 0.6406161 * T, 0.5567530 * T
  local A = cosd(dec) * sind(ra + zeta)
  local B = cosd(theta) * cosd(dec) * cosd(ra + zeta) - sind(theta) * sind(dec)
  local C = sind(theta) * cosd(dec) * cosd(ra + zeta) + cosd(theta) * sind(dec)
  return norm(atan2d(A, B) + z), math.asin(math.max(-1, math.min(1, C))) * deg
end

-- Ecliptic longitude/latitude -> RA/Dec
local function eclToEq(l, b, jd)
  local T = (jd - 2451545.0) / 36525
  local eps = 23.439291 - 0.0130042 * T
  local ra = atan2d(sind(l) * cosd(eps) - math.tan(b * rad) * sind(eps), cosd(l))
  local dec = math.asin(sind(b) * cosd(eps) + cosd(b) * sind(eps) * sind(l)) * deg
  return norm(ra), dec
end

-- Galactic longitude/latitude -> J2000 RA/Dec (used to draw the Milky Way)
function M.GalacticToEq(l, b)
  local rp, dp, lncp = 192.85948, 27.12825, 122.93192
  local sd = sind(dp) * sind(b) + cosd(dp) * cosd(b) * cosd(lncp - l)
  local d = math.asin(sd) * deg
  local y = cosd(b) * sind(lncp - l)
  local x = cosd(dp) * sind(b) - sind(dp) * cosd(b) * cosd(lncp - l)
  return norm(rp + atan2d(y, x)), d
end

-- Orbital elements at J2000 and their change per century:
-- a, a', e, e', I, I', L, L', long. perihelion, rate, long. node, rate
local EL = {
  mercury = { 0.38709927, 0.00000037, 0.20563593, 0.00001906, 7.00497902, -0.00594749, 252.25032350, 149472.67411175, 77.45779628, 0.16047689, 48.33076593, -0.12534081 },
  venus   = { 0.72333566, 0.00000390, 0.00677672, -0.00004107, 3.39467605, -0.00078890, 181.97909950, 58517.81538729, 131.60246718, 0.00268329, 76.67984255, -0.27769418 },
  earth   = { 1.00000261, 0.00000562, 0.01671123, -0.00004392, -0.00001531, -0.01294668, 100.46457166, 35999.37244981, 102.93768193, 0.32327364, 0.0, 0.0 },
  mars    = { 1.52371034, 0.00001847, 0.09339410, 0.00007882, 1.84969142, -0.00813131, -4.55343205, 19140.30268499, -23.94362959, 0.44441088, 49.55953891, -0.29257343 },
  jupiter = { 5.20288700, -0.00011607, 0.04838624, -0.00013253, 1.30439695, -0.00183714, 34.39644051, 3034.74612775, 14.72847983, 0.21252668, 100.47390909, 0.20469106 },
  saturn  = { 9.53667594, -0.00125060, 0.05386179, -0.00050991, 2.48599187, 0.00193609, 49.95424423, 1222.49362201, 92.59887831, -0.41897216, 113.66242448, -0.28867794 },
  uranus  = { 19.18916464, -0.00196176, 0.04725744, -0.00004397, 0.77263783, -0.00242939, 313.23810451, 428.48202785, 170.95427630, 0.40805281, 74.01692503, 0.04240589 },
  neptune = { 30.06992276, 0.00026291, 0.00859048, 0.00005105, 1.77004347, 0.00035372, -55.12002969, 218.45945325, 44.96476227, -0.32241464, 131.78422574, -0.00508664 },
}

-- Heliocentric ecliptic position (AU) from the elements, solving Kepler's equation
local function helio(name, T)
  local e = EL[name]
  local a, ec, I = e[1] + e[2] * T, e[3] + e[4] * T, e[5] + e[6] * T
  local L, wbar, node = e[7] + e[8] * T, e[9] + e[10] * T, e[11] + e[12] * T
  local w = wbar - node
  local Mn = norm(L - wbar); if Mn > 180 then Mn = Mn - 360 end
  local E = Mn + (ec * deg) * sind(Mn)
  for _ = 1, 8 do
    E = E + (Mn - (E - (ec * deg) * sind(E))) / (1 - ec * cosd(E))
  end
  local xp, yp = a * (cosd(E) - ec), a * math.sqrt(1 - ec * ec) * sind(E)
  local cw, sw, cO, sO, cI, sI = cosd(w), sind(w), cosd(node), sind(node), cosd(I), sind(I)
  return (cw * cO - sw * sO * cI) * xp + (-sw * cO - cw * sO * cI) * yp,
         (cw * sO + sw * cO * cI) * xp + (-sw * sO + cw * cO * cI) * yp,
         (sw * sI) * xp + (cw * sI) * yp
end

-- Geocentric RA/Dec of the Sun or a planet
function M.PlanetRaDec(name, jd)
  local T = (jd - 2451545.0) / 36525
  local ex, ey, ez = helio('earth', T)
  local x, y, z
  if name == 'sun' then x, y, z = -ex, -ey, -ez
  else
    local px, py, pz = helio(name, T)
    x, y, z = px - ex, py - ey, pz - ez
  end
  local l = norm(atan2d(y, x)) + 1.3969713 * T     -- precess longitude to date
  local b = atan2d(z, math.sqrt(x * x + y * y))
  return eclToEq(l, b, jd)
end

-- Moon RA/Dec and horizontal parallax
local function moonRaDec(jd)
  local T = (jd - 2451545.0) / 36525
  local l = 218.32 + 481267.881 * T
    + 6.29 * sind(135.0 + 477198.87 * T) - 1.27 * sind(259.3 - 413335.36 * T)
    + 0.66 * sind(235.7 + 890534.22 * T) + 0.21 * sind(269.9 + 954397.74 * T)
    - 0.19 * sind(357.5 + 35999.05 * T) - 0.11 * sind(186.5 + 966404.03 * T)
  local b = 5.13 * sind(93.3 + 483202.02 * T) + 0.28 * sind(228.2 + 960400.89 * T)
    - 0.28 * sind(318.3 + 6003.15 * T) - 0.17 * sind(217.6 - 407332.21 * T)
  local p = 0.9508 + 0.0518 * cosd(135.0 + 477198.87 * T) + 0.0095 * cosd(259.3 - 413335.36 * T)
    + 0.0078 * cosd(235.7 + 890534.22 * T) + 0.0028 * cosd(269.9 + 954397.74 * T)
  local ra, dec = eclToEq(norm(l), b, jd)
  return ra, dec, p
end

-- Moon altitude/azimuth (parallax corrected), fraction lit (0-1), waxing?
function M.Moon(jd, lat, lon)
  local ra, dec, p = moonRaDec(jd)
  local alt, az = M.AltAz(ra, dec, jd, lat, lon)
  alt = alt - p * cosd(alt)
  local sra, sdec = M.PlanetRaDec('sun', jd)
  local cosE = sind(dec) * sind(sdec) + cosd(dec) * cosd(sdec) * cosd(ra - sra)
  return alt, az, (1 - cosE) / 2, norm(ra - sra) < 180
end

-- Sun altitude/azimuth
function M.Sun(jd, lat, lon)
  local ra, dec = M.PlanetRaDec('sun', jd)
  return M.AltAz(ra, dec, jd, lat, lon)
end

-- Finds when an altitude function crosses a threshold between jd0 and jd1.
-- Returns a list of { jd = ..., rising = true/false }, in time order.
-- Steps every 10 minutes, then narrows each crossing to under a minute.
function M.Crossings(altFn, threshold, jd0, jd1)
  local out, step = {}, 10 / 1440
  local tPrev, aPrev = jd0, altFn(jd0) - threshold
  local t = jd0 + step
  while t <= jd1 + 1e-9 do
    local a = altFn(t) - threshold
    if (aPrev < 0) ~= (a < 0) then
      local lo, hi, alo = tPrev, t, aPrev
      for _ = 1, 6 do
        local mid = (lo + hi) / 2
        local am = altFn(mid) - threshold
        if (alo < 0) == (am < 0) then lo, alo = mid, am else hi = mid end
      end
      out[#out + 1] = { jd = (lo + hi) / 2, rising = (aPrev < 0) }
    end
    tPrev, aPrev, t = t, a, t + step
  end
  return out
end

return M
