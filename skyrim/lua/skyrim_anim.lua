--[[
  skyrim_anim.lua

  Fully asset-driven rewrite. Everything the widget shows is drawn by
  this script with Cairo -- conky.text is left essentially empty. That
  is a deliberate choice, not an accident: once real artwork (the paper
  background, the bar texture, icons) has to line up precisely with
  text, mixing conky's native text flow with Lua-drawn graphics is
  exactly what caused the alignment bugs in earlier versions of this
  theme. Drawing everything from one script, in one coordinate system,
  means nothing can drift apart from anything else.

  RUSTIC / PARCHMENT REVISION -- what changed from the original dark-HUD
  version:
    * Background is now the aged-parchment card (images/skyrim-paper.png),
      cover-fit behind a hand-drawn ink border, instead of the solid black
      quest_journal_card.png 3-slice frame.
    * Body text uses "Balgruf Italic" (the Skyrim dialogue-style font).
      The Dragon Word flash additionally renders the Dovah word itself in
      "Dovahkiin Bold" (the dragon-alphabet display font used for Skyrim's
      logo/loading screens) above its Balgruf transliteration + English
      gloss, e.g.:
          [rune-styled] Wuld
          Wuld -- Whirlwind
    * The Weather stat line now draws a small hand-drawn weather icon
      (sun/cloud/rain/snow/storm/fog/wind) next to the text, driven by a
      category token skyrim_weather.sh appends after a "|".
    * The Body Temp stat line now reflects an average of CPU + GPU (+ RAM
      when readable) temperatures via skyrim_bodytemp.sh, and swaps in the
      Survival_Warm/Survival_Cold artwork as its icon when that average
      crosses a hot/cold threshold.

  Assets expected (relative to this script's ~/.config/conky/ install):
    images/skyrim-paper.png              -- parchment background
    images/Tiny_Bar_2.png                -- bar texture
    images/arrows_selected.png           -- default icon used on stat lines
    images/dragon_lair.png               -- emblem drawn below the date
    images/Survival_Warm_LINELESS.png    -- hot Body Temp icon
    images/Survival_Cold_LINELESS.png    -- cold Body Temp icon

  Fonts expected (see README for install steps -- copy the .ttf files into
  ~/.local/share/fonts/ and run `fc-cache -f`):
    "Balgruf Italic"  -- all body/label/value/date text
    "Dovahkiin Bold"  -- title, and the rune rendering of flashed Dragon words
  If fontconfig can't find either, Cairo silently substitutes a fallback --
  text still renders and stays correctly positioned, it just won't look
  like Skyrim's own fonts until they're actually installed.

  IMPORTANT -- keeping conky.conf in sync:
  Since this script draws literally everything, conky.conf's window
  size (minimum_width/minimum_height, and matching maximum_width/
  maximum_height so the window doesn't wobble) needs to match what
  this script expects. WINDOW_W/TOTAL_HEIGHT are computed below and
  printed to conky's log at load time -- copy those numbers into
  conky.conf if you change any layout constant here.
--]]

require 'cairo'
math.randomseed(os.time())

local HOME = os.getenv('HOME')
-- The theme folder: where this file is (…/lua/skyrim_anim.lua), so the theme
-- works from any folder; ~/.config/conky/skyrim when that is unknown.
local THEME_DIR = debug.getinfo(1, 'S').source:match('^@(.*)/lua/[^/]*$')
  or (HOME .. '/.config/conky/skyrim')
local ASSET_DIR = THEME_DIR .. '/images/'

-- ===== Tuning knobs ======================================================
local EASE_FACTOR     = 0.12  -- 0-1, how quickly bars ease toward the real value
local CRIT_THRESHOLD  = 15    -- % remaining before "critical" state kicks in
local FONT_BODY       = "Balgruf"     -- all normal text (family="Balgruf", style="Italic" -- see note below)
local FONT_DOVAH      = "Dovahkiin"   -- title + rune rendering of Dragon words (family="Dovahkiin", style="Bold")
-- IMPORTANT: these must be the font's FAMILY name only, exactly as fontconfig
-- indexes it (check with `fc-list | grep -i balgruf` / `fc-list | grep -i
-- dovahkiin`) -- NOT the style-suffixed "full name". Both these fonts are
-- single-style (Balgruf only ships Italic, Dovahkiin only ships Bold), and
-- their internal font metadata records that as family "Balgruf" + subfamily
-- "Italic" (full name "Balgruf Italic"), and family "Dovahkiin" + subfamily
-- "Bold" (full name "Dovahkiin Bold") respectively. Cairo's toy text API
-- (cairo_select_font_face) does a fontconfig FAMILY match on this string --
-- it does not parse a style word out of a combined "Balgruf Italic" string --
-- so passing the full name here silently fails to match and falls back to
-- a default font. The actual style is requested separately via the
-- slant/weight arguments at each cairo_select_font_face call site instead
-- (CAIRO_FONT_SLANT_ITALIC for Balgruf, CAIRO_FONT_WEIGHT_BOLD for Dovahkiin).
local FONT_TITLE      = FONT_DOVAH    -- header text; replaced together with FONT_BODY below

-- ===== Translations ======================================================
-- Visible text is English unless lua/locale/<lang>.lua exists for the
-- system language (LC_ALL / LC_MESSAGES / LANG). See locale/ru.lua for
-- the format; adding a language means adding one file there.

local function system_language()
  for _, var in ipairs({ 'LC_ALL', 'LC_MESSAGES', 'LANG' }) do
    local v = os.getenv(var)
    if v and v ~= '' then
      return (v:match('^(%a+)') or ''):lower()
    end
  end
  return 'en'
end

local LANG_CODE = system_language()
local TR = {}
do
  local path = THEME_DIR .. '/lua/locale/' .. LANG_CODE .. '.lua'
  local f = io.open(path, 'r')
  if f then
    f:close()
    local ok, t = pcall(dofile, path)
    if ok and type(t) == 'table' then
      TR = t
    else
      print("[skyrim_anim] WARNING: could not load " .. path .. ": " .. tostring(t))
    end
  end
end

-- English text -> text for the current language (unchanged if missing).
local function T(s)
  return (TR.strings and TR.strings[s]) or s
end

-- Balgruf/Dovahkiin are Latin-only; pick the first installed fallback
-- family that covers the language, once at load time.
if TR.fonts then
  local chosen = nil
  for _, family in ipairs(TR.fonts) do
    local p = io.popen('fc-list "' .. family .. ':lang=' .. LANG_CODE .. '" family 2>/dev/null')
    local out = p and p:read('*a') or ''
    if p then p:close() end
    if out ~= '' then chosen = family break end
  end
  FONT_BODY  = chosen or 'serif'
  FONT_TITLE = FONT_BODY
  print("[skyrim_anim] language=" .. LANG_CODE .. ", text font: " .. FONT_BODY)
end

-- skyrim_date.sh prints "Weekday, Month Day (Sign)" in English.
local function localize_date(s)
  if not TR.date_format then return s end
  local weekday, month, day, sign = s:match('^%s*(.-), (.-) (%d+) %((.-)%)%s*$')
  if not weekday then return s end
  local parts = {
    weekday = T(weekday),
    month   = (TR.months and TR.months[month]) or T(month),
    day     = day,
    sign    = T(sign),
  }
  return (TR.date_format:gsub('{(%a+)}', parts))
end

-- conky's ${uptime}, e.g. "3h 23m 32s".
local function localize_uptime(s)
  local units = TR.uptime_units
  if not units then return s end
  return (s:gsub('(%d+)([dhms])', function(n, u) return n .. (units[u] or u) end))
end

-- Body Temp (CPU+GPU[+RAM] average, see skyrim_bodytemp.sh) thresholds
-- for swapping in the Survival_Warm / Survival_Cold artwork as that row's
-- icon. Comfortably between the two, the plain arrow icon is used instead.
local BODY_TEMP_HOT_C  = 70
local BODY_TEMP_COLD_C = 35

-- ===== Ink / parchment palette ==========================================
-- Warm brown ink for body text on parchment, a soft cream for subtle
-- highlights, and an aged-bronze gold for the title/accents.
local INK        = { 0.20, 0.13, 0.07 }
local INK_FAINT  = { 0.35, 0.25, 0.15 }
local PARCH_HI   = { 0.97, 0.93, 0.78 }
local GOLD       = { 0.62, 0.48, 0.18 }
local DOVAH_INK  = { 0.40, 0.22, 0.09 }  -- dried-ink sepia brown, used only for the
                                          -- Dovahkiin-font rune rendering of Dragon
                                          -- words (was gold; read as too yellow)
local TRACK_COLOR = { 0.55, 0.47, 0.32 }  -- aged-vellum shadow for empty bar tracks
                                          -- (was a dark modern-UI gray)

local WINDOW_W        = 460   -- must match conky.conf's minimum_width/maximum_width

-- ----- Known source asset pixel dimensions -----
local PAPER_W, PAPER_H   = 614, 844
local BARTEX_W, BARTEX_H = 3382, 379
local ARROW_W, ARROW_H   = 166, 166
local DRAGON_W, DRAGON_H = 292, 421
local SURV_WARM_W, SURV_WARM_H = 2637, 2736
local SURV_COLD_W, SURV_COLD_H = 2547, 2775

-- Fixed header/footer band heights for the ink border frame. The old
-- card-art version derived these from quest_journal_card.png's own
-- aspect ratio -- the plain parchment background doesn't need that, so
-- these are now just picked-by-eye constants.
local HEADER_HEIGHT  = 62
local FOOTER_HEIGHT  = 26

-- ===== Layout constants (all real pixels, Cairo honors them exactly) ====
local PAD_X              = 24
local HEADER_PAD_AFTER   = 16   -- gap below the header band before content starts
local TITLE_FONT_SIZE    = 24

local ROW_HEIGHT         = 58   -- per main bar: label/value line + bar + gap
local LABEL_FONT_SIZE    = 20
local LABEL_TO_BAR_GAP   = 10
local BAR_HEIGHT         = 22

local BATTERY_ROW_HEIGHT = 58   -- space always reserved, drawn only if a battery exists

local ICON_ROW_HEIGHT    = 40   -- per icon+text stat line
local ICON_SIZE          = 22
local ICON_TEXT_GAP      = 10
local STAT_FONT_SIZE     = 22

local SECTION_GAP        = 16

local DATE_FONT_SIZE     = 21
local TIME_FONT_SIZE     = 18
local DATE_TO_TIME_GAP   = 8
local TIME_TO_MOON_GAP   = 12
local MOON_TO_DRAGON_GAP = 14
local DRAGON_WIDTH       = 90
local DRAGON_HEIGHT      = DRAGON_WIDTH * (DRAGON_H / DRAGON_W)

-- Moon phase readout, drawn with plain Cairo (no image asset needed)
local MOON_RADIUS        = 15
local MOON_FONT_SIZE     = 16
local MOON_LABEL_GAP     = 6
local MOON_ROW_HEIGHT    = (MOON_RADIUS * 2) + MOON_LABEL_GAP + MOON_FONT_SIZE

-- Extra vertical room reserved below the dragon emblem for the Dragon
-- Word flash, which now renders two lines (the Dovahkiin-font rune
-- rendering of the word, then its Balgruf transliteration + gloss)
-- instead of one, as well as for the expanding "FUS RO DAH" shout text.
local WORD_FLASH_PAD = 62

local BARS = {
  { name = 'health',      label = T('Health (CPU)'),  expr = '${cpu cpu0}',                                                       color = { 0.72, 0.14, 0.12 } },
  { name = 'magicka',     label = T('Magicka (GPU)'), expr = '${execi 2 bash ' .. THEME_DIR .. '/scripts/skyrim_gpu.sh}', color = { 0.20, 0.38, 0.62 } },
  { name = 'stamina',     label = T('Stamina (RAM)'), expr = '${memperc}',                                                        color = { 0.28, 0.48, 0.20 } },
  { name = 'carryweight', label = T('Carry Weight (DISK)'),  expr = '${fs_used_perc /}',                                                color = { 0.68, 0.52, 0.14 } },
}

-- `icon` selects what draw_icon_row shows on the left of that row:
--   'arrow'   -- the default arrows_selected.png glyph
--   'weather' -- a small hand-drawn icon chosen from the category token
--               skyrim_weather.sh appends after "|" (see that script)
--   'temp'    -- the default arrow, swapped for Survival_Warm/Cold
--               artwork when the body-temp average crosses a threshold
local STAT_LINES = {
  { label = T('Weather'),       expr = '${execi 900 bash ' .. THEME_DIR .. '/scripts/skyrim_weather.sh}',   suffix = '',    icon = 'weather' },
  { label = T('Body Temp'),     expr = '${execi 5 bash ' .. THEME_DIR .. '/scripts/skyrim_bodytemp.sh}',    suffix = '°C',  icon = 'temp' },
  { label = T('Playtime'),      expr = '${uptime}',                                                                  suffix = '',    icon = 'arrow', localize = localize_uptime },
  { label = T('Followers'),     expr = '${processes}',                                                               suffix = ' ' .. T('active'), icon = 'arrow' },
  { label = T('Current Quest'), expr = '${top name 1}',                                                              suffix = '',    icon = 'arrow' },
}

local BATTERY_CAPACITY_PATH = '/sys/class/power_supply/BAT0/capacity'

-- ===== Battery Check Helper (Defined early to prevent nil reference during load) =====
local function battery_exists()
  local f = io.open(BATTERY_CAPACITY_PATH, 'r')
  if f then f:close() return true end
  return false
end

-- Determine dynamic layout height based on hardware battery status
local active_battery_height = battery_exists() and (BATTERY_ROW_HEIGHT + SECTION_GAP) or 0

-- Total window height this layout needs. Printed once at load time so
-- you can copy it into conky.conf's minimum_height/maximum_height.
local TOTAL_HEIGHT =
  HEADER_HEIGHT + HEADER_PAD_AFTER
  + (ROW_HEIGHT * #BARS) + SECTION_GAP
  + active_battery_height
  + (ICON_ROW_HEIGHT * #STAT_LINES) + SECTION_GAP
  + DATE_FONT_SIZE + DATE_TO_TIME_GAP + TIME_FONT_SIZE + TIME_TO_MOON_GAP
  + MOON_ROW_HEIGHT + MOON_TO_DRAGON_GAP
  + DRAGON_HEIGHT + WORD_FLASH_PAD
  + FOOTER_HEIGHT

print(string.format(
  "[skyrim_anim] WINDOW_W=%d TOTAL_HEIGHT=%d (must match conky.conf's minimum_width/minimum_height; do NOT set maximum_height, it isn't a standard conky setting and can segfault some builds)",
  WINDOW_W, math.ceil(TOTAL_HEIGHT)))

-- ===== Moon phase =========================================================
-- Real-world lunar phase, relabeled as Masser (Tamriel's larger, closer
-- moon) to keep it on-theme. Not an attempt at in-lore Masser/Secunda
-- orbital mechanics -- just a normal moon-phase readout with Skyrim flavor.

local SYNODIC_MONTH     = 29.530588853              -- days between new moons
local REFERENCE_NEW_MOON = 947182440                -- 2000-01-06 18:14 UTC, a known new moon

local MOON_PHASE_NAMES = {
  "New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous",
  "Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent",
}

-- Returns phase_frac in [0,1) (0 = new moon, 0.5 = full moon) and a label.
local function moon_phase()
  local days_since = (os.time() - REFERENCE_NEW_MOON) / 86400
  local phase_frac = (days_since % SYNODIC_MONTH) / SYNODIC_MONTH
  if phase_frac < 0 then phase_frac = phase_frac + 1 end

  local index = math.floor(phase_frac * 8 + 0.5) % 8
  return phase_frac, MOON_PHASE_NAMES[index + 1]
end

-- Draws a lit/shadowed disc for the given phase using two overlapping
-- circle-derived paths (a half-disc plus a scaled "terminator" ellipse),
-- entirely in Cairo -- no moon image asset required.
local function draw_moon(cr, y, ww, phase_frac, phase_name)
  local cx, cy = ww / 2, y + MOON_RADIUS
  local r = MOON_RADIUS
  local light = { 0.95, 0.90, 0.72 }
  local dark   = { 0.16, 0.11, 0.08 }

  cairo_new_sub_path(cr)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  cairo_close_path(cr)
  cairo_set_source_rgba(cr, dark[1], dark[2], dark[3], 1)
  cairo_fill(cr)

  cairo_save(cr)
  cairo_new_sub_path(cr)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  cairo_close_path(cr)
  cairo_clip(cr)

  local angle = phase_frac * 2 * math.pi
  local cos_a = math.cos(angle)
  local waxing = phase_frac <= 0.5

  -- lit half (right side while waxing new->full, left side while waning full->new)
  if waxing then
    cairo_new_sub_path(cr)
    cairo_arc(cr, cx, cy, r, -math.pi / 2, math.pi / 2)
  else
    cairo_new_sub_path(cr)
    cairo_arc(cr, cx, cy, r, math.pi / 2, 3 * math.pi / 2)
  end
  cairo_close_path(cr)
  cairo_set_source_rgba(cr, light[1], light[2], light[3], 1)
  cairo_fill(cr)

  -- terminator: a squashed circle (ellipse) that either paints back over
  -- part of the lit half with shadow (crescent) or extends the lit area
  -- into the dark half (gibbous), depending on which side of the cycle
  -- we're on.
  cairo_save(cr)
  cairo_translate(cr, cx, cy)
  cairo_scale(cr, math.max(math.abs(cos_a), 0.001), 1)
  cairo_new_sub_path(cr)
  cairo_arc(cr, 0, 0, r, 0, 2 * math.pi)
  cairo_close_path(cr)
  cairo_restore(cr)

  local paint_dark = cos_a >= 0
  local col = paint_dark and dark or light
  cairo_set_source_rgba(cr, col[1], col[2], col[3], 1)
  cairo_fill(cr)

  cairo_restore(cr) -- undo disc clip

  -- Runic dial ring, replacing the old plain single-line outline: a thin
  -- engraved inner ring right at the disc edge, then a bezel of tick
  -- marks (longer at four "cardinal" points, like a standing-stone rune
  -- circle or astrolabe) radiating just outside it.
  cairo_new_sub_path(cr)
  cairo_arc(cr, cx, cy, r, 0, 2 * math.pi)
  cairo_close_path(cr)
  cairo_set_source_rgba(cr, INK[1], INK[2], INK[3], 0.6)
  cairo_set_line_width(cr, 1)
  cairo_stroke(cr)

  local ticks = 16
  for i = 0, ticks - 1 do
    local a = (i / ticks) * 2 * math.pi
    local cardinal = (i % 4 == 0)
    local r1 = r + 2
    local r2 = r + (cardinal and 6 or 3.5)
    cairo_move_to(cr, cx + math.cos(a) * r1, cy + math.sin(a) * r1)
    cairo_line_to(cr, cx + math.cos(a) * r2, cy + math.sin(a) * r2)
    cairo_set_source_rgba(cr, GOLD[1], GOLD[2], GOLD[3], cardinal and 0.85 or 0.4)
    cairo_set_line_width(cr, cardinal and 1.3 or 0.7)
    cairo_stroke(cr)
  end

  -- Three faint accent points beyond the bezel -- a small sigil/
  -- constellation rather than a plain dial. Each gets a cheap soft glow
  -- (a larger translucent circle behind a small bright one) instead of a
  -- gradient, matching the low-cost-glow style used elsewhere.
  local star_angles = { -math.pi / 2, math.pi / 2 + 0.5, math.pi + 1.4 }
  for _, a in ipairs(star_angles) do
    local sx = cx + math.cos(a) * (r + 9)
    local sy = cy + math.sin(a) * (r + 9)
    cairo_new_sub_path(cr)
    cairo_arc(cr, sx, sy, 2.4, 0, 2 * math.pi)
    cairo_set_source_rgba(cr, GOLD[1], GOLD[2], GOLD[3], 0.25)
    cairo_fill(cr)
    cairo_new_sub_path(cr)
    cairo_arc(cr, sx, sy, 1.1, 0, 2 * math.pi)
    cairo_set_source_rgba(cr, PARCH_HI[1], PARCH_HI[2], PARCH_HI[3], 0.9)
    cairo_fill(cr)
  end

  cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, MOON_FONT_SIZE)
  cairo_set_source_rgba(cr, INK[1], INK[2], INK[3], 1)
  local label = T("Masser") .. ": " .. T(phase_name)
  local extents = cairo_text_extents_t:create()
  cairo_text_extents(cr, label, extents)
  cairo_move_to(cr, cx - extents.width / 2, cy + r + MOON_LABEL_GAP + MOON_FONT_SIZE - 4)
  cairo_show_text(cr, label)
end

-- ===== Dragon Word Flash ==================================================
-- Occasionally flashes a random Dragon-language word alongside its
-- English gloss, drawn in the same space as (but never overlapping in
-- time with) the "FUS RO DAH" shout text below the dragon emblem.
-- Sourced from the community-compiled Dragon Language dictionary --
-- cleaned up here to short, single-sense glosses that read well as a
-- quick flash of text (citation markers, part-of-speech tags, and
-- unresolved/misspelling-only entries stripped out).
local DRAGON_WORDS = {
  { "Aak", "Guide" },
  { "Aal", "May" },
  { "Aam", "Serve" },
  { "Aan", "A/An, Slaves" },
  { "Aanne", "Slaves" },
  { "Aar", "Servant" },
  { "Aav", "Join" },
  { "Aaz", "Mercy" },
  { "Ag", "Burn" },
  { "Ah", "Hunter" },
  { "Ahmik", "Service" },
  { "Ahmul", "Husband" },
  { "Ahkrin", "Courage" },
  { "Ahraan", "Wound" },
  { "Ahrk", "And" },
  { "Ahrol", "Hill" },
  { "Ahst", "At" },
  { "Ahtiid", "Wear" },
  { "Ahzid", "Bitter" },
  { "Al", "Destroyer" },
  { "Alok", "Arise" },
  { "Alok-Dilon", "Necromancy" },
  { "Alun", "Ever" },
  { "Am", "Lion" },
  { "Amativ", "Forward, Onward" },
  { "Au", "On" },
  { "Aus", "Suffer" },
  { "Balaan", "Worthy" },
  { "Bah", "Wrath" },
  { "Bahlok", "Hunger" },
  { "Bein", "Foul" },
  { "Bex", "Open" },
  { "Beyn", "Scorn" },
  { "Bii", "Blue" },
  { "Bo", "Fly, Move" },
  { "Boaan", "Flown, Arrived" },
  { "Bodiis", "Borrow" },
  { "Bok", "Age" },
  { "Bolaav", "Grant, Granted" },
  { "Bolog", "Beg" },
  { "Bonaar", "Humble, Humbled" },
  { "Bormah", "Father" },
  { "Bovul", "Flee, Fled" },
  { "Boziik", "Bold, Boldly" },
  { "Brendon", "Specter" },
  { "Brii", "Beauty" },
  { "Briinah", "Sister" },
  { "Briinahmaar", "Sisterhood" },
  { "Brit", "Beautiful" },
  { "Brod", "Clan" },
  { "Brom", "North" },
  { "Bron", "Nord" },
  { "Bronjun", "Jarl" },
  { "Bruniik", "Savage" },
  { "Daal", "Return" },
  { "Daan", "Doom" },
  { "Daanik", "Doomed" },
  { "Daar", "This, These" },
  { "Dah", "Push" },
  { "Dahmaan", "Remember" },
  { "Dein", "Keep" },
  { "Deinmaar", "Keeper" },
  { "Denek", "Soil" },
  { "Denos", "Decline" },
  { "Dey", "False, Implausible" },
  { "Deyra", "Daedra" },
  { "Deyto", "Bury" },
  { "Dez", "Fate" },
  { "Dii", "My, Mine" },
  { "Diil", "Undead" },
  { "Diin", "Freeze" },
  { "Diiv", "Wyrm" },
  { "Diivon", "Swallow" },
  { "Dilon", "Dead" },
  { "Dilos", "Deadly" },
  { "Dinok", "Death" },
  { "Dir", "Die" },
  { "Do", "Of, About" },
  { "Dok", "Hound" },
  { "Dov", "Dragons, Dragonkind" },
  { "Dovah", "Dragon" },
  { "Dovahgolz", "Dragonstone" },
  { "Dovahkiin", "Dragonborn" },
  { "Dovahkriid", "Dragonslayer" },
  { "Draal", "Pray" },
  { "Dreh", "To do, Does" },
  { "Drem", "Peace, Patience" },
  { "Drem Yol Lok", "Greetings" },
  { "Drey", "Did" },
  { "Drog", "Lord" },
  { "Drogge", "Lords" },
  { "Drun", "Bring, Brought" },
  { "Du", "Devour" },
  { "Du'ul", "Crown" },
  { "Dukaan", "Dishonor" },
  { "Dun", "Grace" },
  { "Dur", "Curse" },
  { "Dwiin", "Steel" },
  { "Dwiirok", "Carve" },
  { "Ek", "Her" },
  { "Enook", "Each" },
  { "Ensosin", "Bewitch" },
  { "Erei", "Until" },
  { "Eruvos", "Year, Years" },
  { "Evenaar", "Extinguish" },
  { "Evgir", "Season" },
  { "Faad", "Warmth" },
  { "Faal", "The" },
  { "Faas", "Fear" },
  { "Faasnu", "Fearless" },
  { "Faaz", "Pain" },
  { "Fadonne", "Friends" },
  { "Fah", "For" },
  { "Fahdon", "Friend" },
  { "Fahlah", "Flower" },
  { "Fahliil", "Elf" },
  { "Fahluaan", "Gardener" },
  { "Faraan", "Fortune, Wealth" },
  { "Feim", "Fade" },
  { "Fel", "Feral" },
  { "Fen", "Will" },
  { "Fent", "Shall" },
  { "Fey", "Grove" },
  { "Feykro", "Forest" },
  { "Feyn", "Bane" },
  { "Fiik", "Mirror" },
  { "Filok", "Escape" },
  { "Fo", "Frost" },
  { "Fod", "When" },
  { "Fodiiz", "Hoar" },
  { "Folaas", "Wrong" },
  { "Folook", "Haunt" },
  { "Fonaar", "Charge" },
  { "Frin", "Hot, Eagerness" },
  { "Frod", "Field" },
  { "Fron", "Kin, Related" },
  { "Frul", "Ephemeral, Temporary" },
  { "Ful", "So" },
  { "Fun", "Told" },
  { "Fundein", "Unfurled, Unfurl" },
  { "Funt", "Fail" },
  { "Funta", "Failed" },
  { "Fus", "Force" },
  { "Gaaf", "Ghost" },
  { "Gaan", "Stamina" },
  { "Gaar", "Unleash, Release" },
  { "Gahrot", "Steal" },
  { "Gahvon", "Yield" },
  { "Galik", "Pine" },
  { "Gein", "One" },
  { "Gogil", "Goblin" },
  { "Gol", "Earth, Stone" },
  { "Golz", "Stone" },
  { "Golah", "Stubborn" },
  { "Golt", "Ground" },
  { "Goraan", "Young" },
  { "Govey", "Remove" },
  { "Graag", "Green" },
  { "Graan", "Rout" },
  { "Grah", "Battle" },
  { "Grahmindol", "Stratagem, Trick" },
  { "Gram", "Cloud" },
  { "Gravuun", "Autumn" },
  { "Grik", "Such" },
  { "Grind", "Meet" },
  { "Gro", "Is Bound" },
  { "Grohiik", "Wolf" },
  { "Gron", "Bind" },
  { "Gruth", "Betrayal" },
  { "Gut", "Far" },
  { "Haal", "Hand" },
  { "Haalvut", "Touch" },
  { "Haas", "Health" },
  { "Hadrim", "Mind" },
  { "Hah", "Mind, Will" },
  { "Hahkun", "Axe" },
  { "Hahnu", "Dream" },
  { "Hahvulon", "Nightmare, Nightmares" },
  { "Heim", "Forge" },
  { "Het", "Here" },
  { "Hevno", "Brutal" },
  { "Hevnoraak", "Brutality" },
  { "Heyv", "Duty" },
  { "Hi", "You" },
  { "Hin", "Your" },
  { "Hind", "Wish, Hope" },
  { "Hofka", "Steading, House" },
  { "Hokoron", "Enemy, Enemies" },
  { "Hon", "Hear" },
  { "Horvut", "Lure, Trap" },
  { "Hun", "Hero" },
  { "Hungaar", "Heroic" },
  { "Iiz", "Ice" },
  { "In", "Master" },
  { "Inhus", "Mastery" },
  { "Jer", "East" },
  { "Jiid", "Moon" },
  { "Jol", "Unsteady" },
  { "Joor", "Mortal" },
  { "Jot", "Maw" },
  { "Jud", "Queen" },
  { "Jul", "Man, Mankind" },
  { "Jun", "King, Light" },
  { "Kaal", "Champion" },
  { "Kaan", "Kyne" },
  { "Kaaz", "Cat, Khajiit" },
  { "Kah", "Pride" },
  { "Kein", "War" },
  { "Keizaal", "Skyrim" },
  { "Kel", "Elder Scroll" },
  { "Kendov", "Warrior" },
  { "Kest", "Tempest" },
  { "Key", "Horse" },
  { "Keyn", "Anvil" },
  { "Kiim", "Wife" },
  { "Kiin", "Born" },
  { "Kiir", "Child" },
  { "Kinbok", "Leader" },
  { "Kinzon", "Sharp" },
  { "Kip", "Food" },
  { "Klo", "Sand" },
  { "Klov", "Head, Brow" },
  { "Kod", "Wield" },
  { "Kodaav", "Bear" },
  { "Kogaan", "Blessing" },
  { "Kol", "Crag" },
  { "Komeyt", "Issue, Issued" },
  { "Konahrik", "Warlord" },
  { "Koor", "Summer" },
  { "Kopraan", "Body" },
  { "Koraav", "Sees, see" },
  { "Kos", "Be" },
  { "Kosil", "Inner, within" },
  { "Kotin", "Into" },
  { "Krah", "Cold" },
  { "Krasaar", "Sickness" },
  { "Kreh", "Bend" },
  { "Krein", "Sun" },
  { "Kren", "Break" },
  { "Krent", "Broken" },
  { "Krif", "Fight, Fighting" },
  { "Krii", "Kill" },
  { "Kriid", "Slayer" },
  { "Kriin", "Slay" },
  { "Kriist", "Stand" },
  { "Kril", "Brave" },
  { "Krilot", "Valiant" },
  { "Krin", "Courageous" },
  { "Kro", "Sorcerer" },
  { "Kron", "Victory, Win" },
  { "Kroniid", "Conqueror" },
  { "Krosis", "Sorrow, Apologies" },
  { "Kruziik", "Ancient" },
  { "Kul", "Son, Sons" },
  { "Kulaan", "Prince" },
  { "Kulaas", "Princess" },
  { "Laan", "Wanted, Guest" },
  { "Laar", "Water" },
  { "Laas", "Life" },
  { "Laat", "Last" },
  { "Lah", "Magicka" },
  { "Lahney", "Live" },
  { "Lahvraan", "Muster, Gather" },
  { "Lahvu", "Army" },
  { "Lein", "World" },
  { "Liiv", "Wither" },
  { "Lo", "Deceive" },
  { "Lok", "Sky" },
  { "Lon", "Fist" },
  { "Los", "Is" },
  { "Lost", "Have, Was" },
  { "Lot", "Great" },
  { "Lovaas", "Music, Song" },
  { "Luft", "Face" },
  { "Lumnaar", "Valley" },
  { "Lun", "Leech" },
  { "Luv", "Tear, Tears" },
  { "Maar", "Terror" },
  { "Mah", "Fall, Fell" },
  { "Mal", "Little" },
  { "Mey", "Fool" },
  { "Mid", "Loyal" },
  { "Midrot", "Loyalty" },
  { "Miin", "Eye, Eyes" },
  { "Miir", "Path" },
  { "Mindok", "Know, Known" },
  { "Mir", "Allegiance" },
  { "Mon", "Daughter" },
  { "Monah", "Mother" },
  { "Morah", "Concentration, Attention" },
  { "Moro", "Glory" },
  { "Morokei", "Glorious" },
  { "Motmah", "Slip" },
  { "Mu", "We" },
  { "Mul", "Strong, Strength" },
  { "Mulaag", "Strength" },
  { "Mun", "Man" },
  { "Munax", "Cruel" },
  { "Muz", "Men" },
  { "Naak", "Eat" },
  { "Naal", "By" },
  { "Naan", "Any" },
  { "Naar", "Summit" },
  { "Naas", "Tooth" },
  { "Nah", "Fury" },
  { "Nahl", "Living" },
  { "Nahlaas", "Alive" },
  { "Neh", "Never" },
  { "Ney", "Both" },
  { "Ni", "Not" },
  { "Nii", "It" },
  { "Niin", "Them" },
  { "Nikriin", "Coward" },
  { "Nil", "Void" },
  { "Nin", "Sting" },
  { "Nir", "Hunt" },
  { "Nis", "Cannot" },
  { "Nok", "Lie, Lies" },
  { "Nol", "From" },
  { "Nonvul", "Noble" },
  { "Norok", "Fierce, Fiercest" },
  { "Nos", "Strike" },
  { "Nu", "Now" },
  { "Nunon", "Only" },
  { "Nus", "Statue" },
  { "Nust", "They" },
  { "Nuz", "But" },
  { "Oblaan", "End" },
  { "Od", "Snow" },
  { "Ofan", "Give, Bestow" },
  { "Ogiim", "Orc" },
  { "Ok", "His" },
  { "Okaaz", "Sea" },
  { "Ol", "As" },
  { "Om", "Hair" },
  { "On", "Soul, Spirit" },
  { "Onik", "Wise" },
  { "Onikaan", "Wisdom" },
  { "Onikiv", "Enlightenment" },
  { "Osos", "Some" },
  { "Oth", "Orphan" },
  { "Ov", "Trust" },
  { "Paak", "Shame" },
  { "Paal", "Foe, Enemy" },
  { "Paar", "Ambition" },
  { "Paaz", "Fair" },
  { "Pah", "All" },
  { "Pahlok", "Arrogance" },
  { "Pel", "Write" },
  { "Peyt", "Rose" },
  { "Pindaar", "Plains, Plain" },
  { "Pogaan", "Many" },
  { "Pogaas", "Much" },
  { "Pook", "Stink" },
  { "Praal", "Sit, sat" },
  { "Praan", "Rest, Sit" },
  { "Prodah", "Foretell, Foretold" },
  { "Pruzah", "Good" },
  { "Pruzaan", "Best" },
  { "Qah", "Armor" },
  { "Qahnaar", "Vanquish" },
  { "Qalos", "Bow, Touch" },
  { "Qeth", "Bone" },
  { "Qiilaan", "Bow" },
  { "Qolaas", "Herald" },
  { "Qostiid", "Prophecy" },
  { "Qoth", "Tomb, Grave" },
  { "Raal", "Survive, Last" },
  { "Raan", "Animal" },
  { "Rah", "God, Gods" },
  { "Rahgol", "Rage, Anger" },
  { "Rath", "River" },
  { "Rein", "Roar" },
  { "Rek", "She" },
  { "Rel", "Dominate, Domination" },
  { "Revak", "Sacred" },
  { "Reyliik", "Race, Races" },
  { "Reyth", "Tree" },
  { "Rii", "Essence" },
  { "Riik", "Gale" },
  { "Rinik", "Very" },
  { "Ro", "Balance" },
  { "Rok", "He" },
  { "Ron", "Rain" },
  { "Ronaan", "Archer" },
  { "Ronaaz", "Arrow" },
  { "Ros", "Love" },
  { "Rot", "Word, Words" },
  { "Roth", "Vine" },
  { "Rovaan", "Wander" },
  { "Ru", "Run" },
  { "Ruth", "Rage" },
  { "Ruvaak", "Raven" },
  { "Sadon", "Gray, Lose" },
  { "Sah", "Phantom" },
  { "Sahlo", "Weak" },
  { "Sahqo", "Red" },
  { "Sahqon", "Crimson" },
  { "Sahrot", "Mighty" },
  { "Sahvot", "Faith" },
  { "Saviik", "Savior" },
  { "Shaan", "Inspire" },
  { "Shul", "Sun" },
  { "Siigonis", "Lizard, Argonian" },
  { "Siiv", "Find, Found" },
  { "Sil", "Soul" },
  { "Sinak", "Finger, Fingers" },
  { "Sinon", "Instead" },
  { "Sivaas", "Beast" },
  { "Sizaan", "Lost" },
  { "Slen", "Flesh" },
  { "Smoliin", "Passion" },
  { "So", "Sorrow" },
  { "Sod", "Deed, Deeds" },
  { "Sonaak", "Priest" },
  { "Sonaan", "Bard" },
  { "Sos", "Blood" },
  { "Sot", "White" },
  { "Sov", "Spend, Spent" },
  { "Spaan", "Shield" },
  { "Stin", "Free" },
  { "Strun", "Storm" },
  { "Strunmah", "Mountain" },
  { "Su", "Air" },
  { "Sul", "Day" },
  { "Suleyk", "Power" },
  { "Sunvaar", "Beast, Beasts" },
  { "Suvulaan", "Twilight" },
  { "Tah", "Pack" },
  { "Taazokaan", "Tamriel" },
  { "Tafiir", "Thief" },
  { "Tahrodiis", "Treacherous" },
  { "Tahrovin", "Treachery" },
  { "Tey", "Tale" },
  { "Thaarn", "Obedience" },
  { "Thur", "Overlord" },
  { "Thu'um", "Shout" },
  { "Tiid", "Time" },
  { "Tiiraz", "Sad" },
  { "Til", "There" },
  { "Tinvaak", "To Speak, To Talk" },
  { "Togaat", "Attempt" },
  { "Tol", "That" },
  { "Toor", "Inferno" },
  { "Tovit", "Search" },
  { "Tu", "Hammer" },
  { "Tum", "Down" },
  { "Tuz", "Blade" },
  { "Ufiik", "Troll" },
  { "Ul", "Eternity" },
  { "Um", "Twin" },
  { "Unahzaal", "Unending, Ceaseless" },
  { "Unslaad", "Unending, Ceaseless" },
  { "Unt", "Try" },
  { "Us", "Before" },
  { "Uth", "Order, Command" },
  { "Uv", "Or" },
  { "Vaal", "Bay" },
  { "Vah", "Spring" },
  { "Vahdin", "Maiden" },
  { "Vahlok", "Guardian" },
  { "Vahrukt", "Memory" },
  { "Vahzah", "True" },
  { "Vahzen", "Truth" },
  { "Ved", "Black" },
  { "Ven", "Wind, Current" },
  { "Vey", "Cut" },
  { "Veydo", "Grass" },
  { "Veysun", "Ship" },
  { "Vii", "Defeat" },
  { "Viik", "Defeat" },
  { "Viin", "Shine" },
  { "Viing", "Wing" },
  { "Viintaas", "Shining" },
  { "Viir", "Dying" },
  { "Vith", "Serpent" },
  { "Vobalaan", "Unworthy" },
  { "Vod", "Ago" },
  { "Vokrii", "Restore" },
  { "Vokul", "Evil" },
  { "Vokun", "Shadow" },
  { "Vol", "Horror" },
  { "Vonun", "Unseen, Invisible" },
  { "Vos", "Claw" },
  { "Voth", "With" },
  { "Vukein", "Combat" },
  { "Vu", "Dawn" },
  { "Vul", "Dark" },
  { "Vulom", "Darkness" },
  { "Vulon", "Night" },
  { "Vum", "Beard" },
  { "Vur", "Valor" },
  { "Vus", "Nirn" },
  { "Wahl", "Build, Create" },
  { "Wen", "Whose" },
  { "Werid", "Praise" },
  { "Win", "Wage" },
  { "Wix", "Trap" },
  { "Wol", "Oak" },
  { "Wuld", "Whirlwind" },
  { "Wundun", "Travel" },
  { "Wuth", "Old" },
  { "Yah", "Seek" },
  { "Yol", "Fire" },
  { "Yolos", "Flame" },
  { "Yoriik", "March" },
  { "Yuvon", "Gold, Golden" },
  { "Zaam", "Slave" },
  { "Zaan", "Shout, Yell" },
  { "Zah", "Finite" },
  { "Zahkrii", "Sword" },
  { "Zahrahmiik", "Sacrifice" },
  { "Zeim", "Through" },
  { "Zeymah", "Brother, Brothers" },
  { "Zin", "Honor" },
  { "Zind", "Triumph" },
  { "Zoor", "Legend" },
  { "Zorox", "Create" },
  { "Zu'u", "I am" },
  { "Zul", "Voice" },
  { "Zun", "Weapon" },
}

local WORD_FLASH_INTERVAL = 45   -- seconds between flashes (only counts down while not shouting)
local WORD_FLASH_DURATION = 6.0  -- how long each flash stays on screen
local last_word_flash_time = os.time()
local current_word_index   = math.random(#DRAGON_WORDS)

-- ===== Timing & Shout Animation State =====================================
local SHOUT_COOLDOWN   = 300   -- 5 minutes in seconds
local SHOUT_ACTIVE_DUR = 3.0   -- how long the text/rumble animation lasts

-- Set last_shout_time far in the past so the effect triggers IMMEDIATELY on load
local last_shout_time  = os.time() - SHOUT_COOLDOWN

-- ===== Asset loading (once, not per frame) ==============================

local function load_image(filename)
  local ok, surface = pcall(cairo_image_surface_create_from_png, ASSET_DIR .. filename)
  if not ok or surface == nil then
    print("[skyrim_anim] WARNING: failed to load " .. filename .. " -- that element will be skipped")
    return nil
  end
  return surface
end

local paper_surface  = load_image('skyrim-paper.png')
local bar_surface    = load_image('Tiny_Bar_2.png')
local arrow_surface  = load_image('arrows_selected.png')
local dragon_surface = load_image('dragon_lair.png')
local surv_warm_surface = load_image('Survival_Warm_LINELESS.png')
local surv_cold_surface = load_image('Survival_Cold_LINELESS.png')

-- ===== State (eased bar values) ==========================================

local state = {}
for _, b in ipairs(BARS) do
  state[b.name] = { current = 100, target = 100 }
end
local battery_state = { current = 100, target = 100 }

-- ===== Helpers ===========================================================

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

-- Sets `size` as the font size, shrinking it (down to 60%) only when
-- `text` would be wider than `max_w` -- long translations, long process
-- names or a wider fallback font then stay inside the frame instead of
-- running into the label or off the parchment.
local function fit_font_size(cr, text, size, max_w)
  cairo_set_font_size(cr, size)
  local ext = cairo_text_extents_t:create()
  cairo_text_extents(cr, text, ext)
  if max_w > 0 and ext.width > max_w then
    cairo_set_font_size(cr, math.max(size * max_w / ext.width, size * 0.6))
  end
end

local function rounded_rect(cr, x, y, w, h, r)
  cairo_new_sub_path(cr)
  cairo_arc(cr, x + w - r, y + r,     r, -math.pi / 2, 0)
  cairo_arc(cr, x + w - r, y + h - r, r, 0, math.pi / 2)
  cairo_arc(cr, x + r,     y + h - r, r, math.pi / 2, math.pi)
  cairo_arc(cr, x + r,     y + r,     r, math.pi, 3 * math.pi / 2)
  cairo_close_path(cr)
end

-- Draws text with a faint cream halo behind it so colored ink still reads
-- clearly against the busier/lighter parchment background (the old theme
-- could get away with flat colored text because it sat on solid black).
local function show_text_inked(cr, text, x, y, r, g, b, a)
  a = a or 1
  cairo_set_source_rgba(cr, PARCH_HI[1], PARCH_HI[2], PARCH_HI[3], a * 0.5)
  for _, off in ipairs({ {-1,0}, {1,0}, {0,-1}, {0,1} }) do
    cairo_move_to(cr, x + off[1], y + off[2])
    cairo_show_text(cr, text)
  end
  cairo_set_source_rgba(cr, r, g, b, a)
  cairo_move_to(cr, x, y)
  cairo_show_text(cr, text)
end

-- The bar texture (Tiny_Bar_2.png) isn't a pill -- it's a symmetric
-- trapezoid, full width at the top edge and tapering inward toward the
-- bottom edge. Measured directly from the asset: at the bottom row the
-- inset is ~380px out of the source's 379px height. BAR_SLANT captures
-- that as a fraction of height so it scales cleanly to whatever w/h we
-- render the bar at.
local BAR_SLANT = 650 / 379

local function bar_shape_path(cr, x, y, w, h)
  local inset = math.min(h * BAR_SLANT, w / 2)
  cairo_new_sub_path(cr)
  cairo_move_to(cr, x, y)
  cairo_line_to(cr, x + w, y)
  cairo_line_to(cr, x + w - inset, y + h)
  cairo_line_to(cr, x + inset, y + h)
  cairo_close_path(cr)
end

-- Draws the parchment background cover-fit (scaled up just enough that
-- it fully covers the window on both axes, then centered and cropped)
-- rather than the old opaque 3-slice card, plus a simple hand-drawn
-- double ink border with corner ticks to frame the page.
local function draw_background(cr, ww, wh)
  if paper_surface ~= nil then
    local scale = math.max(ww / PAPER_W, wh / PAPER_H)
    local draw_w, draw_h = PAPER_W * scale, PAPER_H * scale
    local off_x, off_y = (ww - draw_w) / 2, (wh - draw_h) / 2

    cairo_save(cr)
    cairo_rectangle(cr, 0, 0, ww, wh)
    cairo_clip(cr)
    cairo_translate(cr, off_x, off_y)
    cairo_scale(cr, scale, scale)
    cairo_set_source_surface(cr, paper_surface, 0, 0)
    cairo_paint(cr)
    cairo_restore(cr)
  else
    -- fallback flat parchment color if the asset failed to load
    cairo_set_source_rgba(cr, 0.86, 0.78, 0.60, 1)
    cairo_rectangle(cr, 0, 0, ww, wh)
    cairo_fill(cr)
  end

  -- soft dark vignette so text stays legible over busier parts of the
  -- paper texture, heaviest at the very edges
  local vgrad = cairo_pattern_create_radial(ww / 2, wh / 2, wh * 0.35, ww / 2, wh / 2, wh * 0.75)
  cairo_pattern_add_color_stop_rgba(vgrad, 0, 0, 0, 0, 0)
  cairo_pattern_add_color_stop_rgba(vgrad, 1, 0.05, 0.03, 0.01, 0.35)
  cairo_set_source(cr, vgrad)
  cairo_rectangle(cr, 0, 0, ww, wh)
  cairo_fill(cr)
  cairo_pattern_destroy(vgrad)

  -- hand-drawn ink border: an outer heavy line, an inset lighter line,
  -- and small corner accent ticks -- evokes an illuminated-manuscript
  -- page border without needing a bespoke frame asset.
  cairo_save(cr)
  cairo_set_source_rgba(cr, GOLD[1], GOLD[2], GOLD[3], 0.85)
  cairo_set_line_width(cr, 3)
  cairo_rectangle(cr, 6, 6, ww - 12, wh - 12)
  cairo_stroke(cr)

  cairo_set_source_rgba(cr, INK[1], INK[2], INK[3], 0.55)
  cairo_set_line_width(cr, 1)
  cairo_rectangle(cr, 11, 11, ww - 22, wh - 22)
  cairo_stroke(cr)

  local tick = 16
  local corners = { {6,6,1,1}, {ww-6,6,-1,1}, {6,wh-6,1,-1}, {ww-6,wh-6,-1,-1} }
  cairo_set_line_width(cr, 3)
  for _, c in ipairs(corners) do
    local cx, cy, sx, sy = c[1], c[2], c[3], c[4]
    cairo_move_to(cr, cx, cy + sy * tick)
    cairo_line_to(cr, cx, cy)
    cairo_line_to(cr, cx + sx * tick, cy)
    cairo_stroke(cr)
  end
  cairo_restore(cr)
end

local function draw_title(cr, ww)
  cairo_select_font_face(cr, FONT_TITLE, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)
  cairo_set_font_size(cr, TITLE_FONT_SIZE)

  local text = T("Dovahkiin Status")
  local extents = cairo_text_extents_t:create()
  cairo_text_extents(cr, text, extents)
  local tx, ty = (ww - extents.width) / 2, (HEADER_HEIGHT + TITLE_FONT_SIZE) / 2 - 6
  show_text_inked(cr, text, tx, ty, GOLD[1], GOLD[2], GOLD[3], 1)

  -- thin flourish rules flanking the title, like a manuscript header
  cairo_set_source_rgba(cr, GOLD[1], GOLD[2], GOLD[3], 0.7)
  cairo_set_line_width(cr, 1)
  local rule_y = ty + 5
  cairo_move_to(cr, PAD_X, rule_y)
  cairo_line_to(cr, tx - 12, rule_y)
  cairo_stroke(cr)
  cairo_move_to(cr, tx + extents.width + 12, rule_y)
  cairo_line_to(cr, ww - PAD_X, rule_y)
  cairo_stroke(cr)
end

-- Cheap deterministic pseudo-random in [-1, 1]. Same seed always gives
-- the same value -- used for the "hand-inked" wobble below so a bar's
-- rough edge is stable frame to frame (no flicker) while still varying
-- from bar to bar and edge to edge.
local function pseudo_rand(seed)
  local v = math.sin(seed * 12.9898) * 43758.5453
  return (v - math.floor(v)) * 2 - 1
end

-- Traces the same trapezoid silhouette as bar_shape_path, but with each
-- edge's midpoint nudged slightly off the straight line -- meant to be
-- STROKED (not filled/clipped) as a wobbly hand-inked border, layered on
-- top of the crisp texture-clipped fill rather than replacing it.
local function rough_bar_path(cr, x, y, w, h, seed)
  local inset = math.min(h * BAR_SLANT, w / 2)
  local j = 0.9 -- max wobble in px -- subtle, not cartoonish

  local tlx, tly = x, y
  local trx, tr_y = x + w, y
  local brx, bry = x + w - inset, y + h
  local blx, bly = x + inset, y + h

  local function mid(ax, ay, bx, by, s)
    local mx, my = (ax + bx) / 2, (ay + by) / 2
    return mx + pseudo_rand(s) * j, my + pseudo_rand(s + 91.7) * j
  end

  local tmx, tmy = mid(tlx, tly, trx, tr_y, seed + 1)
  local rmx, rmy = mid(trx, tr_y, brx, bry, seed + 2)
  local bmx, bmy = mid(brx, bry, blx, bly, seed + 3)
  local lmx, lmy = mid(blx, bly, tlx, tly, seed + 4)

  cairo_new_sub_path(cr)
  cairo_move_to(cr, tlx, tly)
  cairo_line_to(cr, tmx, tmy)
  cairo_line_to(cr, trx, tr_y)
  cairo_line_to(cr, rmx, rmy)
  cairo_line_to(cr, brx, bry)
  cairo_line_to(cr, bmx, bmy)
  cairo_line_to(cr, blx, bly)
  cairo_line_to(cr, lmx, lmy)
  cairo_close_path(cr)
end

-- Overlays a crop of the parchment texture on top of a bar (clipped to
-- its trapezoid), so a flat tint reads as pigment sitting on textured
-- paper rather than a flat modern UI block -- the tinted-texture trick
-- above discards all of the source art's own internal shading (Cairo's
-- IN operator keeps only its alpha silhouette), so this grain is the
-- only source of any internal variation in the final fill.
local function draw_bar_grain(cr, x, y, w, h, seed, alpha)
  if paper_surface == nil or w < 2 then return end
  local crop_w, crop_h = 220, 70
  local max_x = math.max(PAPER_W - crop_w, 1)
  local max_y = math.max(PAPER_H - crop_h, 1)
  local crop_x = (seed * 137) % max_x
  local crop_y = (seed * 71) % max_y

  cairo_save(cr)
  bar_shape_path(cr, x, y, w, h)
  cairo_clip(cr)
  cairo_translate(cr, x, y)
  cairo_scale(cr, w / crop_w, h / crop_h)
  cairo_set_source_surface(cr, paper_surface, -crop_x, -crop_y)
  cairo_paint_with_alpha(cr, alpha)
  cairo_restore(cr)
end

-- Colorizes the bar texture and handles the active-fill glow. The bar
-- fill and the glow both trace the same trapezoid path as the real bar
-- texture (see bar_shape_path above) -- previously the fill was a plain
-- rectangle (or later, a rounded pill) while the glow was a separate,
-- differently-shaped outline, so neither actually matched the bar art's
-- slanted edges. `seed` drives the hand-inked wobble and grain sampling
-- (pass a value that's stable per bar/row -- see draw_bar_row).
local function draw_tinted_texture(cr, x, y, full_w, h, r, g, b, alpha, glow_intensity, fill_percent, seed)
  fill_percent = fill_percent or 1.0   -- 1.0 = full width (for track and glow)
  seed = seed or 0

  local draw_w = full_w * fill_percent
  if draw_w < 2 then draw_w = 2 end

  if bar_surface == nil then
    -- fallback
    bar_shape_path(cr, x, y, full_w, h)
    cairo_set_source_rgba(cr, r, g, b, alpha)
    cairo_fill(cr)
    return
  end

  -- === Create tinted full-width texture ===
  local tmp_w, tmp_h = math.ceil(full_w), math.ceil(h)
  local tmp = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, tmp_w, tmp_h)
  local tcr = cairo_create(tmp)

  cairo_save(tcr)
  cairo_scale(tcr, full_w / BARTEX_W, h / BARTEX_H)
  cairo_set_source_surface(tcr, bar_surface, 0, 0)
  cairo_paint_with_alpha(tcr, alpha)
  cairo_restore(tcr)

  cairo_set_operator(tcr, CAIRO_OPERATOR_IN)
  cairo_set_source_rgba(tcr, r, g, b, 1)
  cairo_paint(tcr)
  cairo_destroy(tcr)

  -- === Draw only the filled portion, as its own trapezoid ===
  -- Clip to a trapezoid sized to draw_w (the current fill width), not
  -- full_w -- this is what actually makes the moving fill match the
  -- glow's trapezoid rather than having a straight-cut right edge.
  cairo_save(cr)
  bar_shape_path(cr, x, y, draw_w, h)
  cairo_clip(cr)

  cairo_set_source_surface(cr, tmp, x, y)
  cairo_paint(cr)

  cairo_restore(cr)
  cairo_surface_destroy(tmp)

  -- Parchment grain breaking up the otherwise perfectly flat tint.
  draw_bar_grain(cr, x, y, draw_w, h, seed, 0.28)

  -- === Hand-inked outline -- always drawn, on both the empty track and
  -- the active fill -- a wobbly double stroke in dark ink rather than a
  -- laser-straight vector line. ===
  cairo_save(cr)
  rough_bar_path(cr, x, y, draw_w, h, seed)
  cairo_set_source_rgba(cr, INK[1], INK[2], INK[3], 0.5)
  cairo_set_line_width(cr, 1.3)
  cairo_stroke(cr)
  rough_bar_path(cr, x, y, draw_w, h, seed + 5.3)
  cairo_set_source_rgba(cr, INK[1], INK[2], INK[3], 0.25)
  cairo_set_line_width(cr, 0.8)
  cairo_stroke(cr)
  cairo_restore(cr)

  -- === Soft, subdued glow for the active fill only -- a muted, ink-
  -- warmed pulse rather than a bright saturated neon halo. ===
  if glow_intensity and glow_intensity > 0 then
    cairo_save(cr)
    local gr = r * 0.7 + INK[1] * 0.3
    local gg = g * 0.7 + INK[2] * 0.3
    local gb = b * 0.7 + INK[3] * 0.3
    local layers = 3
    for i = layers, 1, -1 do
      local spread = i * 1.6
      local layer_alpha = glow_intensity * (1 - (i - 1) / layers) * 0.4
      bar_shape_path(cr, x - spread, y - spread, full_w + spread * 2, h + spread * 2)
      cairo_set_source_rgba(cr, gr, gg, gb, layer_alpha)
      cairo_set_line_width(cr, 2)
      cairo_stroke(cr)
    end
    cairo_restore(cr)
  end
end

local function draw_bar_row(cr, y, ww, label, color, current, pulse)
  local r, g, b = color[1], color[2], color[3]

  -- Stable per-row seed for the hand-inked wobble/grain sampling, so
  -- each stat's bar has a consistent "personality" but they don't all
  -- look identical -- derived from the label so no call site needs to
  -- change.
  local seed = 0
  for i = 1, #label do
    seed = seed + label:byte(i) * i
  end

  cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, LABEL_FONT_SIZE)
  show_text_inked(cr, label .. ":", PAD_X, y + LABEL_FONT_SIZE, r, g, b, 1)

  local value_text = string.format("%d%%", math.floor(current + 0.5))
  local extents = cairo_text_extents_t:create()
  cairo_text_extents(cr, value_text, extents)
  show_text_inked(cr, value_text, ww - PAD_X - extents.width, y + LABEL_FONT_SIZE, r, g, b, 1)

  local bar_y = y + LABEL_FONT_SIZE + LABEL_TO_BAR_GAP
  local bar_w = ww - PAD_X * 2

  -- empty track: aged-vellum tone, not a dark modern-UI groove
  draw_tinted_texture(cr, PAD_X, bar_y, bar_w, BAR_HEIGHT, TRACK_COLOR[1], TRACK_COLOR[2], TRACK_COLOR[3], 0.45, 0, 1.0, seed)

  -- filled portion with dynamic active glow borders. Baseline raised so
  -- the glow reads clearly even at its dimmest, with a wider pulse swing
  -- for a more noticeable breathing effect. The fill's own alpha pulses
  -- too, so the bar itself brightens slightly in sync with the glow.
  local fill_percent = current / 100
  local glow_val = 0.55 + (pulse * 0.45)
  local fill_alpha = 0.85 + (pulse * 0.15)
  draw_tinted_texture(cr, PAD_X, bar_y, bar_w, BAR_HEIGHT, r, g, b, fill_alpha, glow_val, fill_percent, seed + 17)
end

-- Small hand-drawn (vector, no image asset) weather glyphs, colored to
-- suit a parchment page rather than photorealistic icon art. `category`
-- is the token skyrim_weather.sh appends after "|" in its output.
local function draw_weather_icon(cr, cx, cy, size, category)
  local r = size / 2
  cairo_save(cr)
  cairo_translate(cr, cx, cy)

  if category == 'clear' or category == 'hot' then
    local sun = category == 'hot' and { 0.75, 0.30, 0.10 } or GOLD
    cairo_set_source_rgba(cr, sun[1], sun[2], sun[3], 1)
    for i = 0, 7 do
      local a = i * math.pi / 4
      cairo_move_to(cr, math.cos(a) * r * 0.55, math.sin(a) * r * 0.55)
      cairo_line_to(cr, math.cos(a) * r, math.sin(a) * r)
      cairo_set_line_width(cr, 1.6)
      cairo_stroke(cr)
    end
    cairo_new_sub_path(cr)
    cairo_arc(cr, 0, 0, r * 0.5, 0, 2 * math.pi)
    cairo_fill(cr)

  elseif category == 'cloud' or category == 'overcast' then
    cairo_set_source_rgba(cr, INK_FAINT[1], INK_FAINT[2], INK_FAINT[3], 1)
    cairo_new_sub_path(cr); cairo_arc(cr, -r*0.35, r*0.15, r*0.42, 0, 2*math.pi)
    cairo_new_sub_path(cr); cairo_arc(cr,  r*0.15, -r*0.05, r*0.5, 0, 2*math.pi)
    cairo_new_sub_path(cr); cairo_arc(cr,  r*0.5,  r*0.2, r*0.32, 0, 2*math.pi)
    cairo_fill(cr)

  elseif category == 'rain' or category == 'storm' then
    cairo_set_source_rgba(cr, INK_FAINT[1], INK_FAINT[2], INK_FAINT[3], 1)
    cairo_new_sub_path(cr); cairo_arc(cr, -r*0.2, -r*0.1, r*0.5, 0, 2*math.pi)
    cairo_new_sub_path(cr); cairo_arc(cr,  r*0.3, -r*0.15, r*0.35, 0, 2*math.pi)
    cairo_fill(cr)
    cairo_set_source_rgba(cr, 0.20, 0.30, 0.45, 1)
    cairo_set_line_width(cr, 1.6)
    for _, dx in ipairs({-r*0.3, 0, r*0.35}) do
      cairo_move_to(cr, dx, r*0.35)
      cairo_line_to(cr, dx - r*0.12, r*0.85)
      cairo_stroke(cr)
    end
    if category == 'storm' then
      cairo_set_source_rgba(cr, 0.55, 0.42, 0.10, 1)
      cairo_move_to(cr, r*0.05, r*0.3)
      cairo_line_to(cr, -r*0.15, r*0.7)
      cairo_line_to(cr, r*0.05, r*0.7)
      cairo_line_to(cr, -r*0.1, r*1.05)
      cairo_stroke(cr)
    end

  elseif category == 'snow' or category == 'cold' then
    cairo_set_source_rgba(cr, 0.30, 0.42, 0.55, 1)
    cairo_set_line_width(cr, 1.6)
    for i = 0, 2 do
      local a = i * math.pi / 3
      cairo_move_to(cr, -math.cos(a)*r*0.8, -math.sin(a)*r*0.8)
      cairo_line_to(cr,  math.cos(a)*r*0.8,  math.sin(a)*r*0.8)
      cairo_stroke(cr)
    end

  elseif category == 'fog' then
    cairo_set_source_rgba(cr, INK_FAINT[1], INK_FAINT[2], INK_FAINT[3], 0.9)
    cairo_set_line_width(cr, 2)
    for i, dy in ipairs({-r*0.4, 0, r*0.4}) do
      cairo_move_to(cr, -r*0.75, dy)
      cairo_line_to(cr,  r*0.75, dy)
      cairo_stroke(cr)
    end

  elseif category == 'wind' then
    cairo_set_source_rgba(cr, INK_FAINT[1], INK_FAINT[2], INK_FAINT[3], 1)
    cairo_set_line_width(cr, 1.8)
    for i, dy in ipairs({-r*0.35, r*0, r*0.35}) do
      cairo_move_to(cr, -r*0.8, dy)
      cairo_line_to(cr, r*0.5 - (i%2)*r*0.2, dy)
      cairo_line_to(cr, r*0.7 - (i%2)*r*0.2, dy - r*0.18)
      cairo_stroke(cr)
    end

  elseif category == 'dust' then
    cairo_set_source_rgba(cr, 0.55, 0.42, 0.20, 1)
    for _, p in ipairs({{-r*0.4,-r*0.2},{r*0.1,-r*0.4},{r*0.4,r*0.1},{-r*0.1,r*0.4}}) do
      cairo_new_sub_path(cr)
      cairo_arc(cr, p[1], p[2], r*0.14, 0, 2*math.pi)
      cairo_fill(cr)
    end

  else -- unknown / mist fallback: a plain diamond, echoing arrows_selected.png
    cairo_set_source_rgba(cr, GOLD[1], GOLD[2], GOLD[3], 1)
    cairo_move_to(cr, 0, -r); cairo_line_to(cr, r, 0)
    cairo_line_to(cr, 0, r); cairo_line_to(cr, -r, 0)
    cairo_close_path(cr)
    cairo_set_line_width(cr, 1.6)
    cairo_stroke(cr)
  end

  cairo_restore(cr)
end

-- Draws the Survival_Warm/Survival_Cold artwork (aspect-correct, fit
-- inside a size x size box) in place of the default arrow icon.
local function draw_survival_icon(cr, x, y, size, kind)
  local surf, sw, sh
  if kind == 'warm' then
    surf, sw, sh = surv_warm_surface, SURV_WARM_W, SURV_WARM_H
  else
    surf, sw, sh = surv_cold_surface, SURV_COLD_W, SURV_COLD_H
  end
  if surf == nil then return false end

  local scale = math.min(size / sw, size / sh)
  local dw, dh = sw * scale, sh * scale
  cairo_save(cr)
  cairo_translate(cr, x + (size - dw) / 2, y + (size - dh) / 2)
  cairo_scale(cr, scale, scale)
  cairo_set_source_surface(cr, surf, 0, 0)
  cairo_paint(cr)
  cairo_restore(cr)
  return true
end

-- icon_kind: 'arrow' (default), 'weather' (uses icon_extra as the
-- category token), or 'temp' (swaps to Survival_Warm/Cold artwork when
-- icon_extra, the numeric body-temp average, crosses a threshold).
local function draw_icon_row(cr, y, ww, label, value_text, icon_kind, icon_extra)
  local icon_y = y + (ICON_ROW_HEIGHT - ICON_SIZE) / 2
  local drew_custom = false

  if icon_kind == 'weather' then
    draw_weather_icon(cr, PAD_X + ICON_SIZE / 2, icon_y + ICON_SIZE / 2, ICON_SIZE, icon_extra)
    drew_custom = true
  elseif icon_kind == 'temp' then
    local t = tonumber(icon_extra)
    if t ~= nil and t >= BODY_TEMP_HOT_C then
      drew_custom = draw_survival_icon(cr, PAD_X, icon_y, ICON_SIZE, 'warm')
    elseif t ~= nil and t <= BODY_TEMP_COLD_C then
      drew_custom = draw_survival_icon(cr, PAD_X, icon_y, ICON_SIZE, 'cold')
    end
  end

  if not drew_custom and arrow_surface ~= nil then
    cairo_save(cr)
    cairo_translate(cr, PAD_X, icon_y)
    cairo_scale(cr, ICON_SIZE / ARROW_W, ICON_SIZE / ARROW_H)
    cairo_set_source_surface(cr, arrow_surface, 0, 0)
    cairo_paint(cr)
    cairo_restore(cr)
  end

  local text_x = PAD_X + ICON_SIZE + ICON_TEXT_GAP

  cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, STAT_FONT_SIZE)
  show_text_inked(cr, label .. ":", text_x, y + (ICON_ROW_HEIGHT + STAT_FONT_SIZE) / 2 - 4, INK[1], INK[2], INK[3], 1)

  local extents = cairo_text_extents_t:create()
  cairo_text_extents(cr, label .. ":", extents)
  local value_max_w = ww - PAD_X - (text_x + extents.width + 12)
  fit_font_size(cr, value_text, STAT_FONT_SIZE, value_max_w)
  cairo_text_extents(cr, value_text, extents)
  show_text_inked(cr, value_text, ww - PAD_X - extents.width, y + (ICON_ROW_HEIGHT + STAT_FONT_SIZE) / 2 - 4, INK[1], INK[2], INK[3], 1)
end

-- Handles displaying aligned dates, time, shaking skull, and expanding shout text
local function draw_date_and_dragon(cr, y, ww, pulse)
  cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, DATE_FONT_SIZE)

  local date_text = localize_date(conky_parse('${execi 60 bash ' .. THEME_DIR .. '/scripts/skyrim_date.sh}'))
  local extents = cairo_text_extents_t:create()
  fit_font_size(cr, date_text, DATE_FONT_SIZE, ww - PAD_X * 2)
  cairo_text_extents(cr, date_text, extents)
  show_text_inked(cr, date_text, (ww - extents.width) / 2, y + DATE_FONT_SIZE, INK[1], INK[2], INK[3], 1)

  local time_y = y + DATE_FONT_SIZE + DATE_TO_TIME_GAP
  cairo_set_font_size(cr, TIME_FONT_SIZE)
  local time_text = conky_parse('${time %H:%M:%S}')
  cairo_text_extents(cr, time_text, extents)
  show_text_inked(cr, time_text, (ww - extents.width) / 2, time_y + TIME_FONT_SIZE, INK[1], INK[2], INK[3], 1)

  local moon_y = time_y + TIME_FONT_SIZE + TIME_TO_MOON_GAP
  local phase_frac, phase_name = moon_phase()
  draw_moon(cr, moon_y, ww, phase_frac, phase_name)

  -- Determine timing bounds
  local now = os.time()
  local elapsed = now - last_shout_time
  local remaining = SHOUT_COOLDOWN - elapsed

  local shaking = false
  local shake_x, shake_y = 0, 0
  local shout_progress = 0.0

  if elapsed < SHOUT_ACTIVE_DUR then
    -- ACTIVE SHOUT (Shaking HUD)
    shaking = true
    math.randomseed(math.floor(os.clock() * 1000))
    shake_x = math.random(-4, 4)
    shake_y = math.random(-4, 4)
    shout_progress = elapsed / SHOUT_ACTIVE_DUR
  elseif remaining < 0 then
    -- Loop Time Limit Exceeded, trigger next automatic execution cycle
    last_shout_time = now
    elapsed = 0
    remaining = SHOUT_COOLDOWN
  end

  local dragon_y = moon_y + MOON_ROW_HEIGHT + MOON_TO_DRAGON_GAP
  local dragon_cx = ww / 2 + shake_x
  local dragon_cy = dragon_y + DRAGON_HEIGHT / 2 + shake_y

  -- 0. BLUE SHOUT SHOCKWAVE -- a few staggered expanding rings plus a
  -- soft radial glow, centered on the dragon and timed to the same
  -- shout_progress as the rumble/text, so it fades out right as the
  -- shout ends. Drawn before the dragon so the emblem sits on top of it.
  if shaking then
    cairo_save(cr)
    local rings = 3
    for i = 1, rings do
      -- stagger so the rings trail one another like an actual shockwave
      local ring_progress = clamp(shout_progress - (i - 1) * 0.15, 0, 1)
      if ring_progress > 0 then
        local ring_r = (DRAGON_WIDTH * 0.4) + ring_progress * (DRAGON_WIDTH * 1.4)
        local ring_alpha = (1 - ring_progress) * 0.55
        cairo_new_sub_path(cr)
        cairo_arc(cr, dragon_cx, dragon_cy, ring_r, 0, 2 * math.pi)
        cairo_set_source_rgba(cr, 0.35, 0.65, 1.0, ring_alpha)
        cairo_set_line_width(cr, 3)
        cairo_stroke(cr)
      end
    end

    local core_alpha = (1 - shout_progress) * 0.35
    local grad = cairo_pattern_create_radial(dragon_cx, dragon_cy, 2, dragon_cx, dragon_cy, DRAGON_WIDTH)
    cairo_pattern_add_color_stop_rgba(grad, 0, 0.4, 0.7, 1.0, core_alpha)
    cairo_pattern_add_color_stop_rgba(grad, 1, 0.4, 0.7, 1.0, 0)
    cairo_set_source(cr, grad)
    cairo_new_sub_path(cr)
    cairo_arc(cr, dragon_cx, dragon_cy, DRAGON_WIDTH, 0, 2 * math.pi)
    cairo_fill(cr)
    cairo_pattern_destroy(grad)
    cairo_restore(cr)
  end

  -- 1. DRAW THE DRAGON EMBLEM (Shakes when shout is active)
  if dragon_surface ~= nil then
    cairo_save(cr)
    cairo_translate(cr, (ww - DRAGON_WIDTH) / 2 + shake_x, dragon_y + shake_y)
    cairo_scale(cr, DRAGON_WIDTH / DRAGON_W, DRAGON_HEIGHT / DRAGON_H)
    cairo_set_source_surface(cr, dragon_surface, 0, 0)
    cairo_paint(cr)
    cairo_restore(cr)
  end

  -- 2. DRAW THE EXPANDING "FUS RO DAH" SHOUT TEXT BELOW -- otherwise, in
  -- that same space, occasionally flash a random Dragon word and its
  -- English gloss. These are mutually exclusive in time (the word flash
  -- only ever triggers in the "else" branch here), so it can never
  -- overlap or interrupt the shout.
  if shaking and shout_progress < 1.0 then
    cairo_save(cr)
    cairo_select_font_face(cr, FONT_DOVAH, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)

    local font_sz = 14 + (shout_progress * 26)
    cairo_set_font_size(cr, font_sz)

    local text_alpha = 1.0 - shout_progress

    local shout_text = "FUS  RO  DAH !!!"
    local ext = cairo_text_extents_t:create()
    cairo_text_extents(cr, shout_text, ext)

    local text_y = dragon_y + DRAGON_HEIGHT + (shout_progress * 45) + shake_y
    show_text_inked(cr, shout_text, (ww - ext.width) / 2 + shake_x, text_y, 0.55, 0.20, 0.12, text_alpha)

    cairo_restore(cr)
  else
    local flash_elapsed = now - last_word_flash_time
    if flash_elapsed >= WORD_FLASH_INTERVAL then
      last_word_flash_time = now
      current_word_index = math.random(#DRAGON_WORDS)
      flash_elapsed = 0
    end

    if flash_elapsed < WORD_FLASH_DURATION then
      local word = DRAGON_WORDS[current_word_index]
      local progress = flash_elapsed / WORD_FLASH_DURATION
      local flash_alpha = math.sin(progress * math.pi) -- fade in, hold, fade out

      cairo_save(cr)

      -- Line 1: the word itself, rendered in the Dovahkiin (dragon-alphabet)
      -- display font -- this is the new "print the Dovahkiin font version"
      -- feature.
      cairo_select_font_face(cr, FONT_DOVAH, CAIRO_FONT_SLANT_NORMAL, CAIRO_FONT_WEIGHT_BOLD)
      cairo_set_font_size(cr, 26)
      local ext = cairo_text_extents_t:create()
      cairo_text_extents(cr, word[1], ext)
      local rune_y = dragon_y + DRAGON_HEIGHT + 22
      show_text_inked(cr, word[1], (ww - ext.width) / 2, rune_y, DOVAH_INK[1], DOVAH_INK[2], DOVAH_INK[3], flash_alpha)

      -- Line 2: Balgruf transliteration + English gloss, as before.
      cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
      cairo_set_font_size(cr, 18)
      local gloss = (TR.dragon_words and TR.dragon_words[word[1]]) or word[2]
      local flash_text = word[1] .. "  --  " .. gloss
      cairo_text_extents(cr, flash_text, ext)
      local gloss_y = rune_y + 22
      show_text_inked(cr, flash_text, (ww - ext.width) / 2, gloss_y, INK[1], INK[2], INK[3], flash_alpha)

      cairo_restore(cr)
    end
  end
end

local function draw_aura(cr, ww, wh, danger, pulse)
  local r = 0.2 + danger * 0.75
  local g = 0.8 - danger * 0.65
  local b = clamp(0.3 - danger * 0.3, 0, 1)

  local base_alpha = 0.30 + pulse * 0.25
  local layers = 4
  for i = 1, layers do
    local inset = (i - 1) * 3
    local alpha = base_alpha * (1 - (i - 1) / layers)
    rounded_rect(cr, inset, inset, ww - inset * 2, wh - inset * 2, 14)
    cairo_set_source_rgba(cr, r, g, b, alpha)
    cairo_set_line_width(cr, 2)
    cairo_stroke(cr)
  end
end

local function draw_critical_overlay(cr, ww, wh, pulse)
  local alpha = 0.10 + pulse * 0.14

  local grad = cairo_pattern_create_radial(ww / 2, wh / 2, wh * 0.15, ww / 2, wh / 2, wh * 0.8)
  cairo_pattern_add_color_stop_rgba(grad, 0, 0.6, 0, 0, 0)
  cairo_pattern_add_color_stop_rgba(grad, 1, 0.6, 0, 0, alpha)
  cairo_set_source(cr, grad)
  cairo_rectangle(cr, 0, 0, ww, wh)
  cairo_fill(cr)
  cairo_pattern_destroy(grad)

  local text = T("A resource is critically low")
  cairo_select_font_face(cr, FONT_BODY, CAIRO_FONT_SLANT_ITALIC, CAIRO_FONT_WEIGHT_NORMAL)
  cairo_set_font_size(cr, 14)
  cairo_set_source_rgba(cr, 1, 0.3, 0.3, 0.5 + pulse * 0.4)

  local extents = cairo_text_extents_t:create()
  cairo_text_extents(cr, text, extents)
  cairo_move_to(cr, (ww - extents.width) / 2, 16)
  cairo_show_text(cr, text)
end

-- ===== Entry point =======================================================

-- Current conky exposes conky_surface() as "the preferred, backend-agnostic
-- way to obtain a drawing surface" and marks conky_window.display/drawable/
-- visual as deprecated (and on some builds/backends they're simply nil now,
-- which is what made the old cairo_xlib_surface_create(...) call here
-- segfault). Prefer conky_surface() when it exists; fall back to the old
-- xlib path for older conky builds that don't have it yet. Conky owns and
-- reuses the surface conky_surface() returns, so -- unlike the surface we
-- build ourselves in the fallback path -- it must NOT be destroyed here.

local function get_draw_surface()
  if conky_window == nil then return nil end
  local ww, wh = conky_window.width, conky_window.height
  if ww == nil or wh == nil or ww == 0 or wh == 0 then return nil end

  if conky_surface ~= nil then
    local cs = conky_surface()
    if cs == nil then return nil end
    return cs, ww, wh, false -- false = conky owns this surface, don't destroy it
  end

  if conky_window.display == nil then return nil end
  local cs = cairo_xlib_surface_create(conky_window.display, conky_window.drawable, conky_window.visual, ww, wh)
  return cs, ww, wh, true -- true = we created it, we must destroy it
end

local function main_draw_impl()
  local cs, ww, wh, owns_surface = get_draw_surface()
  if cs == nil then return end

  local cr = cairo_create(cs)

  draw_background(cr, ww, wh)
  draw_title(cr, ww)

  local y = HEADER_HEIGHT + HEADER_PAD_AFTER
  local worst = 100
  local pulse = (math.sin(os.clock() * 5.5) + 1) / 2 -- High speed calculation for rendering glowing aura speed

  for _, bar in ipairs(BARS) do
    local s = state[bar.name]
    local raw = tonumber(conky_parse(bar.expr)) or 0
    local remaining = clamp(100 - raw, 0, 100)
    s.target = remaining
    s.current = s.current + (s.target - s.current) * EASE_FACTOR

    draw_bar_row(cr, y, ww, bar.label, bar.color, s.current, pulse)
    if s.current < worst then worst = s.current end
    y = y + ROW_HEIGHT
  end

  -- Only add spacing and draw if a battery actually exists on this hardware
  if battery_exists() then
    y = y + SECTION_GAP
    local raw = tonumber(conky_parse('${battery_percent BAT0}')) or 100
    battery_state.target = clamp(raw, 0, 100)
    battery_state.current = battery_state.current + (battery_state.target - battery_state.current) * EASE_FACTOR
    draw_bar_row(cr, y, ww, T('Potions Remaining'), { 0.75, 0.25, 0.85 }, battery_state.current, pulse)
    y = y + BATTERY_ROW_HEIGHT
  end

  -- Standard single gap before starting the stat icons list
  y = y + SECTION_GAP

  for _, line in ipairs(STAT_LINES) do
    local raw_value = conky_parse(line.expr)
    local display_value, icon_extra = raw_value, nil

    if line.icon == 'weather' then
      -- skyrim_weather.sh outputs "Flavor Text|category" -- split those
      -- apart so the category drives the icon but never shows as text.
      local flavor, category = raw_value:match('^(.-)|(%S+)%s*$')
      display_value = T(flavor or raw_value)
      icon_extra = category or 'unknown'
    elseif line.icon == 'temp' then
      icon_extra = raw_value
      display_value = T(raw_value)
    end
    if line.localize then
      display_value = line.localize(display_value)
    end

    draw_icon_row(cr, y, ww, line.label, display_value .. line.suffix, line.icon, icon_extra)
    y = y + ICON_ROW_HEIGHT
  end

  y = y + SECTION_GAP

  draw_date_and_dragon(cr, y, ww, pulse)

  local danger = clamp(1 - (worst / 100), 0, 1)
  draw_aura(cr, ww, wh, danger, pulse)
  if worst < CRIT_THRESHOLD then
    draw_critical_overlay(cr, ww, wh, pulse)
  end

  cairo_destroy(cr)
  if owns_surface then
    cairo_surface_destroy(cs)
  end
end

function conky_main_draw()
  local ok, err = pcall(main_draw_impl)
  if not ok then
    print("[skyrim_anim] draw error: " .. tostring(err))
  end
end
