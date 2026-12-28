# Nocturne

**Nocturne is a suite of Rainmeter skins.** It started off as a helpful widget for astronomers and is now an expanding set of tools.

![Nocturne skins on the desktop](docs/nocturne-desktop.png)

![All the Nocturne skins, including tonight's sky map](docs/nocturne-all.png)

---

## The skins

| Skin | What it shows |
|---|---|
| **Nocturne Launcher** | A small launchpad to open and close the widgets. It displays a digital clock, a live CPU and memory graph, tonight's moon with a coloured sky hint, and a link to tonight's sky map. Click each section of the launcher to open or close the other skins. |
| **Nocturne Cloud Forecast** | A 7-night astronomy outlook. It shows sunrise, sunset, astronomical darkness, moon phase and Clear Outside's hour-by-hour viewing rating from 18:00 to 06:00 for each night. |
| **Nocturne Clock** | It shows the time and date, the weather now, today's forecast temperatures and rain for the next 12 hours in 2-hour steps, and a 3-day outlook. |
| **Nocturne Console** | It shows CPU, memory, disk and battery, plus the time since the PC was last switched on or woken. |
| **Nocturne Sky Map** | Tonight's sky map: an all-sky map for your location showing stars, constellations, the Milky Way, planets, the Moon and tonight's top 5 deep-sky objects, with a panel showing the Sun and Moon through the night, darkness and cloud. |

### Nocturne Launcher

- **CLOCK:** click to show or hide Nocturne Clock.
- **CONSOLE:** a graph of the last two minutes of CPU (blue) and memory (grey) use. Click to show or hide Nocturne Console.
- **CLOUD FORECAST:** tonight's moon, your location and a sky hint dot. Click to show or hide Nocturne Cloud Forecast.
  - 🟢 Green: 3 or more hours of astronomical darkness rated Good by Clear Outside tonight
  - 🟠 Amber: at least one hour rated Good or OK
  - 🔴 Red: every dark hour rated Bad
  - ⚪ Grey: no forecast data yet
- **TONIGHT'S SKY MAP:** a small sky-map icon. Click to show or hide Nocturne Sky Map.

### Nocturne Cloud Forecast

The location is customisable in the shared settings file (see [Settings](#settings)).

One row per night, today plus the next six:
- **DAY:** the day and date.
- **RISE and SET:** sunrise and sunset times.
- **ASTRO DARK:** when astronomical darkness starts and ends. In midsummer at UK latitudes there may be none.
- **MOON:** the phase, drawn with the right amount lit, and the percentage of the Moon lit.
- **18:00 → 06:00:** 12 squares, one for each hour from 18:00 to 06:00, coloured to match the traffic lights on clearoutside.com:
  - green: rated Good
  - amber: rated OK
  - red: rated Bad

  Clear Outside's rating takes more than cloud cover into account, so an hour with some cloud can still be OK and a clearer-looking hour can be Bad. If the site ever stops showing its ratings, the squares fall back to cloud cover: green at 25% or less, amber up to 60%, red above that.
  - Faded squares fall outside astronomical darkness.
- **CLEAR:** the number of hours of astronomical darkness rated Good.

Hover over a row for more detail: civil and nautical darkness, moonrise and moonset, and the average cloud cover during darkness. Click to open the full forecast on Clear Outside.

The forecast refreshes once every hour.

### Nocturne Clock

- Time and date.
- The weather now, for example *7°C · ☁ Overcast*, with today's high and low, chance of rain and wind speed.
- **Next 12 hours:** temperature and chance of rain or snow at 2-hour intervals.
- **Next 3 days:** a weather symbol, high and low, and chance of rain or snow.

Symbols: ☀ clear · ⛅ partly cloudy · ☁ overcast · ≋ fog · ☂ rain · ❄ snow · ⚡ thunder

The forecast refreshes every 30 minutes.

### Nocturne Console

- **CPU and Memory:** the bars turn orange above 80%.
- **Disk C:** free space, with a bar showing how full the drive is.
- **Battery:** charge level, and either time left or "on mains". This row hides itself on PCs without a battery.
- **Since start:** how long since the PC was last switched on or woken from sleep. Windows *Fast Startup* means a normal shutdown doesn't reset the usual uptime counter, so Nocturne reads the last boot or wake time instead.

### Nocturne Sky Map

**Tonight's sky map.** A round map of the whole sky above your location, like a planisphere held overhead. It shows what's up tonight, where to look, and when the dark, clear hours are. It's useful for planning a session, or for checking which bright "star" is actually a planet.

- **The dome:** the centre is straight up (the zenith) and the edge is the horizon, with north at the top and east on the left. To match the sky, face south and hold it above your head, or turn it so the direction you're facing is at the bottom.
  - Stars are drawn larger when brighter, and the brightest have a soft glow.
  - About 25 of the main constellations are traced in blue and named, and the Milky Way is shown where it really lies.
- **Planets and Moon:** coloured dots with rings and labels. The Moon is drawn with its current phase.
- **Deep sky top 5:** the five best showpiece objects for the chosen time, such as galaxies, clusters and nebulae. The skin picks bright objects more than 30° up, with no more than two of any type, and numbers them on the dome.
- **Show the sky at:** buttons for 18:00, 20:00, 22:00, 00:00, 02:00 and 04:00. The map opens at 22:00 by default.
- **Show names:** turn **Constellations**, **Stars**, **Planets** and **Deep sky** names on or off. Constellation names are on and star names are off at first. Your choices are remembered, and names that would overlap are left out, so all four can be on at once.
- **Hover** over a planet, a bright star or a numbered object to see its name, direction and height.

The **TONIGHT** panel puts the whole night on one 16:00–08:00 timeline:
- a chart of the **Sun's and Moon's height**, with a dashed horizon line
- a **light bar** fading from day through twilight to full dark
- Clear Outside's **hourly rating** underneath, in the same colours, so you can spot clear, dark windows
- a blue line marking **now**

All positions are calculated on your PC, with no web requests. The cloud row uses the forecast that the Cloud Forecast and Launcher skins already download.

---

## Installing

1. Install [Rainmeter](https://www.rainmeter.net/) 4.5 or later, if you don't already have it. Rainmeter is currently only available for Windows.
2. Download **`Nocturne_1.2.rmskin`** from the [Releases](../../releases) page.
3. Double-click the file and choose **Install**.

The Launcher appears on the right of your screen. Click its sections to open the other skins. The first time each skin opens, it moves itself into a column on the right-hand side, and after that it stays wherever you drag it.

**Tip:** with *Snap to edges* turned on (right-click a skin › Settings), skins snap neatly to each other and to the screen edges as you drag them.

---

## Settings

Every skin reads from one shared file: `Skins\Nocturne\@Resources\Settings.inc`. To open it, right-click any Nocturne skin and choose **Edit settings**. After saving, right-click a skin and choose **Refresh all** to apply your changes.

| Setting | What it does | Default |
|---|---|---|
| `Lat`, `Lon` | Your location in decimal degrees. These are the same numbers as in a [Clear Outside](https://clearoutside.com/) forecast URL. | `51.44`, `-2.69` (Failand) |
| `LocationName` | A display name. Leave it blank to use the name Clear Outside gives. | *(blank)* |
| `UpdateMinutes` | How often the astronomy forecast is fetched. | `60` |
| `ClearMax` | Backup only: cloud % at or below which an hour counts as clear (green), if Clear Outside stops showing its ratings. | `25` |
| `PartlyMax` | Backup only: cloud % at or below which an hour counts as partly cloudy (amber). | `60` |
| `Color…`, `Font…` | Colours and fonts for the whole suite. | Dark navy theme |
| `SkyHour` | The hour the Sky Map shows when it opens (0–23). | `22` |
| `Dock…` | Where the skins first appear on screen. | Right-hand column |

**Finding your coordinates:** go to [clearoutside.com](https://clearoutside.com/), search for your observing site, and copy the two numbers from the forecast page's address, for example `clearoutside.com/forecast/51.44/-2.69`.

### Right-click menu options

- **Refresh forecast now** (Cloud Forecast, Launcher) or **Refresh weather now** (Clock): fetch fresh data straight away.
- **Move to starting position:** put a skin back in its default place.
- **Edit settings:** open `Settings.inc`.

---

## Data sources and credits

- **Astronomy forecast:** [Clear Outside](https://clearoutside.com/), by [First Light Optics](https://www.firstlightoptics.com/). Nocturne reads the public forecast page no more than once an hour, and the Cloud Forecast and Launcher share each download. Nocturne isn't affiliated with or endorsed by Clear Outside or First Light Optics. If you find their forecasts useful, please visit the site and support them.
- **Weather:** [Open-Meteo](https://open-meteo.com/). This is a free API with no key needed, and its data is licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The Clock fetches every 30 minutes.
- **System information:** Rainmeter's built-in measures and plugins (CPU, PhysicalMemory, FreeDiskSpace, PowerPlugin, SysInfo, RunCommand).
- **Sky positions** (Sky Map) are calculated with standard published methods. Checked against the astropy library, they're accurate to within about 0.2°, less than a pixel on the dome.
  - planets: JPL's *Keplerian Elements for Approximate Positions of the Major Planets* (E. M. Standish)
  - the Moon: the *Astronomical Almanac* low-precision series
  - stars: J2000 catalogue positions

Because Nocturne reads the Clear Outside web page, a change to that site could stop the Cloud Forecast skin working. If it shows *"No data – page layout may have changed"*, please [open an issue](../../issues).

---

## How it works (if you want to customise it further)

```
Skins\Nocturne\
├── @Resources\
│   ├── Settings.inc      shared settings (location, colours, fonts)
│   ├── Nocturne.lua      reads the Clear Outside page; draws Cloud Forecast and Launcher data
│   ├── SkyMap.lua        draws the sky map and its panel
│   ├── SkyMath.lua       astronomy calculations (pure Lua, no Rainmeter calls)
│   └── SkyData.lua       bright stars, constellation lines and deep-sky list
├── Launcher\Launcher.ini
├── CloudForecast\CloudForecast.ini
├── Clock\Clock.ini
├── Console\Console.ini
└── SkyMap\SkyMap.ini
```

- **Cloud Forecast and Launcher** both run `Nocturne.lua`:
  - The script downloads the Clear Outside page, reads it as plain text, and saves what it finds to a small cache file in `@Resources`.
  - Both skins read that cache, so the site is only asked once per update period.
  - A lock file stops the two skins from downloading at the same time, and makes them wait 10 minutes after a failed download.
- **Clock** gets the weather from Open-Meteo's JSON API with a single Rainmeter WebParser measure.
- **Console** uses Rainmeter's built-in system measures. For "Since start", it also runs a short hidden PowerShell command every 15 minutes.
- **Sky Map** works everything out on your PC from the date, time and location, then draws the map with Rainmeter shape meters. It redraws when you click a time button, when a new night starts at 12:00, and when new cloud data arrives. Otherwise it only moves the "now" line once a minute. You can add stars, constellation lines or deep-sky objects in `SkyData.lua`.

Every file is commented, so it should be easy to change colours, sizes, columns or wording. The parsing functions in `Nocturne.lua` don't depend on Rainmeter, so you can test them with any Lua 5.1 interpreter.

---

## Licence

Nocturne is released under the [Creative Commons Attribution-NonCommercial-ShareAlike 3.0](https://creativecommons.org/licenses/by-nc-sa/3.0/) licence, the usual licence for Rainmeter skins. You're welcome to use, change and share it for non-commercial purposes, as long as you give credit and share your changes under the same licence.

Forecast and weather data belong to their providers. See [Data sources and credits](#data-sources-and-credits).
