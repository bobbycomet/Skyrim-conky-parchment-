-- Stricter smoke test: every stub that wraps a real cairo_t-taking
-- function asserts its first argument really is "a cairo context" (as
-- returned by our fake cairo_create), the same way real tolua bindings
-- expect a cairo_t* and not, say, a bare number from a color table with
-- the `cr` argument accidentally dropped. This is what should have
-- caught the missing-`cr` bug before it ever reached a real conky.

package.loaded['cairo'] = {}

local function noop() end

local function assert_cr(cr, fname)
  if type(cr) ~= 'table' or not cr.__is_cairo_context then
    error(fname .. "() called with a non-cairo_t first argument (got " ..
          tostring(cr) .. ") -- almost certainly a missing/misordered `cr` parameter", 2)
  end
end

local function cr_stub(fname, fn)
  return function(cr, ...)
    assert_cr(cr, fname)
    if fn then return fn(cr, ...) end
  end
end

_G.cairo_xlib_surface_create = function() return { __is_cairo_surface = true } end
_G.cairo_create = function() return { __is_cairo_context = true } end
_G.cairo_destroy = cr_stub('cairo_destroy')
_G.cairo_surface_destroy = noop
_G.cairo_new_sub_path = cr_stub('cairo_new_sub_path')
_G.cairo_arc = cr_stub('cairo_arc')
_G.cairo_close_path = cr_stub('cairo_close_path')
_G.cairo_set_source_rgba = cr_stub('cairo_set_source_rgba')
_G.cairo_fill = cr_stub('cairo_fill')
_G.cairo_save = cr_stub('cairo_save')
_G.cairo_restore = cr_stub('cairo_restore')
_G.cairo_clip = cr_stub('cairo_clip')
_G.cairo_rectangle = cr_stub('cairo_rectangle')
_G.cairo_set_line_width = cr_stub('cairo_set_line_width')
_G.cairo_move_to = cr_stub('cairo_move_to')
_G.cairo_line_to = cr_stub('cairo_line_to')
_G.cairo_stroke = cr_stub('cairo_stroke')
_G.cairo_translate = cr_stub('cairo_translate')
_G.cairo_scale = cr_stub('cairo_scale')
_G.cairo_set_operator = cr_stub('cairo_set_operator')
_G.cairo_paint = cr_stub('cairo_paint')
_G.cairo_paint_with_alpha = cr_stub('cairo_paint_with_alpha')
_G.cairo_pattern_create_linear = function() return { __is_cairo_pattern = true } end
_G.cairo_pattern_create_radial = function() return { __is_cairo_pattern = true } end
_G.cairo_pattern_add_color_stop_rgba = noop
_G.cairo_set_source = cr_stub('cairo_set_source')
_G.cairo_set_source_surface = cr_stub('cairo_set_source_surface')
_G.cairo_pattern_destroy = noop
_G.cairo_select_font_face = cr_stub('cairo_select_font_face')
_G.cairo_set_font_size = cr_stub('cairo_set_font_size')
_G.cairo_show_text = cr_stub('cairo_show_text')
_G.cairo_text_extents = function(cr, text, ext) assert_cr(cr, 'cairo_text_extents'); ext.width = #text * 7 end
_G.CAIRO_FONT_SLANT_NORMAL = 0
_G.CAIRO_FONT_WEIGHT_BOLD = 1
_G.CAIRO_FONT_WEIGHT_NORMAL = 0
_G.CAIRO_OPERATOR_IN = 1
_G.CAIRO_OPERATOR_OVER = 2
_G.cairo_text_extents_t = { create = function() return { width = 0 } end }
_G.CAIRO_FORMAT_ARGB32 = 0
_G.cairo_image_surface_create = function() return { __is_cairo_surface = true } end

_G.cairo_image_surface_create_from_png = function(path)
  if path:find('missing_asset') then
    error("simulated missing file: " .. path)
  end
  return { __is_cairo_surface = true, __fake_surface = path }
end

_G.conky_window = { display = 1, drawable = 1, visual = 1, width = 460, height = 900 }

-- conky_main_draw wraps each frame in its own pcall (so a real conky
-- keeps running/retrying instead of dying outright on a draw bug), which
-- means a plain dofile+call loop here would never actually see the error
-- surface -- it'd just print "[skyrim_anim] draw error: ..." and move on,
-- letting a broken frame slip through as if nothing happened. Intercept
-- print() to catch that specific message and fail the test properly.
local saw_draw_error = false
local real_print = print
_G.print = function(...)
  local parts = {}
  for i, v in ipairs({...}) do parts[i] = tostring(v) end
  local msg = table.concat(parts, "\t")
  if msg:find("draw error:", 1, true) then
    saw_draw_error = true
  end
  real_print(...)
end

local fake_values = {
  ['${cpu cpu0}'] = 20, ['${memperc}'] = 40, ['${fs_used_perc /}'] = 55,
  ['${uptime}'] = '1d 2h 3m', ['${processes}'] = '210', ['${top name 1}'] = 'firefox',
  ['${battery_percent BAT0}'] = 87, ['${time %H:%M:%S}'] = '13:37:00',
}
local frame = 0
_G.conky_parse = function(expr)
  if expr:find('skyrim_gpu_temp') then return "35" end
  if expr:find('skyrim_gpu') then return "33" end
  if expr:find('skyrim_temp') then return "57" end
  if expr:find('skyrim_bodytemp') then return "50" end
  if expr:find('skyrim_net') then return "123KB/s / 45KB/s" end
  if expr:find('skyrim_date') then return "Turdas, Sun's Height 14" end
  if expr:find('skyrim_weather') then return "Whiterun Skies|cloud" end
  if expr == '${memperc}' then
    frame = frame + 1
    if frame > 5 then return "92" end
    return "40"
  end
  return tostring(fake_values[expr] or 0)
end

dofile('lua/skyrim_anim.lua')

for i = 1, 10 do
  conky_main_draw()
end

if saw_draw_error then
  real_print("STRICT SMOKE TEST FAILED - at least one frame raised a draw error (see [skyrim_anim] draw error: lines above)")
  os.exit(1)
else
  real_print("STRICT SMOKE TEST OK - no cairo-arg-type errors across 10 simulated frames")
end
