-- HueShiftedRamp.lua
-- Generates a hue-shifted color ramp from a palette selection.
-- Select 2+ colors in the palette, then run via File > Scripts > HueShiftedRamp

-- ─────────────────────────────────────────────
-- Color math
-- ─────────────────────────────────────────────

local function rgbToHsl(r, g, b)
  r, g, b = r / 255, g / 255, b / 255
  local mx = math.max(r, g, b)
  local mn = math.min(r, g, b)
  local h, s, l = 0, 0, (mx + mn) / 2
  if mx ~= mn then
    local d = mx - mn
    s = l > 0.5 and d / (2 - mx - mn) or d / (mx + mn)
    if     mx == r then h = (g - b) / d + (g < b and 6 or 0)
    elseif mx == g then h = (b - r) / d + 2
    else               h = (r - g) / d + 4
    end
    h = h / 6
  end
  return h * 360, s * 100, l * 100
end

local function hslToRgb(h, s, l)
  h = ((h % 360) + 360) % 360
  s = math.max(0, math.min(100, s)) / 100
  l = math.max(0, math.min(100, l)) / 100
  local c = (1 - math.abs(2 * l - 1)) * s
  local x = c * (1 - math.abs((h / 60) % 2 - 1))
  local m = l - c / 2
  local r, g, b
  if     h < 60  then r, g, b = c, x, 0
  elseif h < 120 then r, g, b = x, c, 0
  elseif h < 180 then r, g, b = 0, c, x
  elseif h < 240 then r, g, b = 0, x, c
  elseif h < 300 then r, g, b = x, 0, c
  else               r, g, b = c, 0, x
  end
  return
    math.floor((r + m) * 255 + 0.5),
    math.floor((g + m) * 255 + 0.5),
    math.floor((b + m) * 255 + 0.5)
end

local function lerpHue(a, b, t)
  local d = b - a
  if d >  180 then d = d - 360 end
  if d < -180 then d = d + 360 end
  return a + d * t
end

local function applyEase(f, easing)
  if     easing == "ease-in"   then return f * f
  elseif easing == "ease-out"  then return 1 - (1 - f) * (1 - f)
  elseif easing == "ease-both" then
    return f < 0.5 and (2 * f * f) or (1 - 2 * (1 - f) * (1 - f))
  end
  return f
end

-- ─────────────────────────────────────────────
-- Lighting presets
-- ─────────────────────────────────────────────

local WARM_HUE = 40
local COOL_HUE = 220
local VERSION  = "1.0"

local LIGHTING_LABELS = {
  "Warm Highlights / Cool Shadows",
  "Cool Highlights / Warm Shadows",
  "Warm Highlights / Warm Shadows",
  "Cool Highlights / Cool Shadows",
  "Custom",
}
local LIGHTING_PRESETS = {
  { shadow = COOL_HUE, highlight = WARM_HUE },
  { shadow = WARM_HUE, highlight = COOL_HUE },
  { shadow = WARM_HUE, highlight = WARM_HUE },
  { shadow = COOL_HUE, highlight = COOL_HUE },
  nil,
}
local LIGHTING_HINTS = {
  { "Sunlight, fire, candles.", "Most natural for outdoor and warm indoor scenes." },
  { "Neon lighting, overcast skies, bounce light.", "Good for moody or artificial lighting." },
  { "Golden hour, deep interiors, candlelit rooms.", "Everything shifts toward orange." },
  { "Moonlight, ice, fog, cold fluorescents.", "Everything shifts toward blue-purple." },
  { "Set your own target hues for full control.", "" },
}

local function getTargetHues(state)
  if state.lightingIdx == 5 then
    return state.customShadowHue, state.customHighlightHue
  end
  local p = LIGHTING_PRESETS[state.lightingIdx]
  return p.shadow, p.highlight
end

-- ─────────────────────────────────────────────
-- Preset file I/O
-- Stored alongside the script as HueShiftedRamp_presets.lua
-- ─────────────────────────────────────────────

-- Resolve the folder the script lives in
local SCRIPT_DIR = (debug.getinfo(1, "S").source:match("@?(.+[\\/])") or "./")
local PRESETS_PATH = SCRIPT_DIR .. "HueShiftedRamp_presets.lua"

-- Serialize a value to a Lua literal string (numbers, strings, booleans, tables)
local function serialize(val, indent)
  indent = indent or ""
  local t = type(val)
  if t == "number"  then return tostring(val)
  elseif t == "boolean" then return tostring(val)
  elseif t == "string"  then return string.format("%q", val)
  elseif t == "table"   then
    local inner = indent .. "  "
    local parts = {}
    for k, v in pairs(val) do
      local key = type(k) == "string"
        and ("[" .. string.format("%q", k) .. "]")
        or  ("[" .. tostring(k) .. "]")
      table.insert(parts, inner .. key .. " = " .. serialize(v, inner))
    end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. indent .. "}"
  end
  return "nil"
end

-- Write the presets table to disk
local function savePresetsFile(presets)
  local f = io.open(PRESETS_PATH, "w")
  if not f then return false end
  f:write("-- HueShiftedRamp presets (auto-generated, do not hand-edit keys)\n")
  f:write("return " .. serialize(presets) .. "\n")
  f:close()
  return true
end

-- Load presets from disk; returns {} if file missing or corrupt
local function loadPresetsFile()
  local ok, result = pcall(dofile, PRESETS_PATH)
  if ok and type(result) == "table" then return result end
  return {}
end

-- Sorted list of preset names for the combobox
local function presetNames(presets)
  local names = {}
  for k in pairs(presets) do table.insert(names, k) end
  table.sort(names)
  return names
end

-- ─────────────────────────────────────────────
-- Ramp generation
-- ─────────────────────────────────────────────

local function generateRamp(state)
  local bH, bS, bL = rgbToHsl(
    state.baseColor.red,
    state.baseColor.green,
    state.baseColor.blue
  )
  local shadowTarget, highlightTarget = getTargetHues(state)
  local total  = state.shadowCount + 1 + state.highlightCount
  local colors = {}

  for i = 0, total - 1 do
    local slotIdx = i + 1

    if i == state.shadowCount then
      colors[slotIdx] = Color{
        r = state.baseColor.red,
        g = state.baseColor.green,
        b = state.baseColor.blue,
        a = 255
      }

    elseif i < state.shadowCount then
      local steps = state.shadowCount
      local f  = (steps - i) / steps
      local fe = applyEase(f, state.shadowEasing)
      local lDark = math.max(5, bL - state.shadowRange)
      local l     = bL + (lDark - bL) * fe
      local h = lerpHue(bH, shadowTarget, (state.shadowShift / 100) * f)
      local r, g, b = hslToRgb(h, bS, l)
      colors[slotIdx] = Color{ r = r, g = g, b = b, a = 255 }

    else
      local steps = state.highlightCount
      local f  = (i - state.shadowCount) / steps
      local fe = applyEase(f, state.highlightEasing)
      local lBright = math.min(95, bL + state.highlightRange)
      local l       = bL + (lBright - bL) * fe
      local h = lerpHue(bH, highlightTarget, (state.highlightShift / 100) * f)
      local r, g, b = hslToRgb(h, bS, l)
      colors[slotIdx] = Color{ r = r, g = g, b = b, a = 255 }
    end
  end

  return colors
end

-- ─────────────────────────────────────────────
-- Color space canvas
-- ─────────────────────────────────────────────

local CW, CH = 240, 100

local function buildVizImage(state)
  local ramp = generateRamp(state)
  local sinSum, cosSum = 0, 0
  for _, c in ipairs(ramp) do
    local h = rgbToHsl(c.red, c.green, c.blue)
    sinSum = sinSum + math.sin(h * math.pi / 180)
    cosSum = cosSum + math.cos(h * math.pi / 180)
  end
  local meanHue  = (math.atan(sinSum, cosSum) * 180 / math.pi + 360) % 360
  local hueStart = meanHue - 180

  local img = Image(CW, CH, ColorMode.RGB)
  for py = 0, CH - 1 do
    for px = 0, CW - 1 do
      local hue = ((hueStart + (px / CW) * 360) % 360 + 360) % 360
      local lig = 95 - (py / (CH - 1)) * 90
      local r, g, b = hslToRgb(hue, 65, lig)
      img:putPixel(px, py, app.pixelColor.rgba(r, g, b, 255))
    end
  end

  local function hueToX(h)
    local offset = ((h - hueStart) % 360 + 360) % 360
    return math.floor((offset / 360) * (CW - 1))
  end

  local function drawDot(cx, cy, radius, cr, cg, cb, isBase)
    for dy = -radius - 3, radius + 3 do
      for dx = -radius - 3, radius + 3 do
        local d2  = dx * dx + dy * dy
        local px_ = cx + dx
        local py_ = cy + dy
        if px_ >= 0 and px_ < CW and py_ >= 0 and py_ < CH then
          if d2 <= radius * radius then
            img:putPixel(px_, py_, app.pixelColor.rgba(cr, cg, cb, 255))
          elseif d2 <= (radius + 1.2) * (radius + 1.2) then
            img:putPixel(px_, py_, app.pixelColor.rgba(0, 0, 0, 255))
          elseif isBase and d2 <= (radius + 3) * (radius + 3) then
            img:putPixel(px_, py_, app.pixelColor.rgba(255, 255, 255, 220))
          end
        end
      end
    end
  end

  local baseSlot = state.shadowCount + 1
  for i, c in ipairs(ramp) do
    local h, _, l = rgbToHsl(c.red, c.green, c.blue)
    local x = hueToX(h)
    local y = math.floor(((95 - l) / 90) * (CH - 1))
    drawDot(x, y, i == baseSlot and 5 or 3, c.red, c.green, c.blue, i == baseSlot)
  end

  return img
end


-- ─────────────────────────────────────────────
-- Plugin init
-- ─────────────────────────────────────────────

function init(plugin)
  plugin:newCommand{
    id    = "HueShiftedRamp",
    title = "Hue Shifted Color Ramp",
    group = "palette_generation",
    onclick = function()
  -- ─────────────────────────────────────────────
  -- Validate selection
  -- ─────────────────────────────────────────────
  
  local spr = app.activeSprite
  if not spr then return end
  
  local pal          = spr.palettes[1]
  local selectedIdxs = app.range.colors
  if #selectedIdxs < 2 then
    app.alert("Select two or more colors in the palette.")
    return
  end
  
  table.sort(selectedIdxs)
  local total = #selectedIdxs
  
  local originals = {}
  for i, idx in ipairs(selectedIdxs) do
    originals[i] = pal:getColor(idx)
  end
  
  local defaultBase      = app.fgColor
  local available        = total - 1
  local defaultHighlight = math.floor(available / 2)
  local defaultShadow    = available - defaultHighlight
  
  -- ─────────────────────────────────────────────
  -- Defaults
  -- ─────────────────────────────────────────────
  
  local DEFAULTS = {
    highlightCount     = defaultHighlight,
    shadowCount        = defaultShadow,
    highlightRange     = 30,
    shadowRange        = 35,
    highlightShift     = 75,
    shadowShift        = 75,
    highlightEasing    = "linear",
    shadowEasing       = "linear",
    lightingIdx        = 1,
    customHighlightHue = WARM_HUE,
    customShadowHue    = COOL_HUE,
    darkToLight        = true,
  }
  
  -- ─────────────────────────────────────────────
  -- State
  -- ─────────────────────────────────────────────
  
  local state = {
    baseColor          = defaultBase,
    highlightCount     = DEFAULTS.highlightCount,
    shadowCount        = DEFAULTS.shadowCount,
    highlightRange     = DEFAULTS.highlightRange,
    shadowRange        = DEFAULTS.shadowRange,
    highlightShift     = DEFAULTS.highlightShift,
    shadowShift        = DEFAULTS.shadowShift,
    highlightEasing    = DEFAULTS.highlightEasing,
    shadowEasing       = DEFAULTS.shadowEasing,
    lightingIdx        = DEFAULTS.lightingIdx,
    customHighlightHue = DEFAULTS.customHighlightHue,
    customShadowHue    = DEFAULTS.customShadowHue,
    darkToLight        = DEFAULTS.darkToLight,
    preview            = true,
  }
  
  -- ─────────────────────────────────────────────
  -- Palette apply / restore
  -- ─────────────────────────────────────────────
  
  local previewTxCount = 0  -- counts preview transactions so we can undo them on close
  
  local function applyRamp()
    app.transaction("Ramp Preview", function()
      local ramp = generateRamp(state)
      local n = #ramp
      for i, idx in ipairs(selectedIdxs) do
        local src = state.darkToLight and ramp[i] or ramp[n + 1 - i]
        if src then pal:setColor(idx, src) end
      end
    end)
    previewTxCount = previewTxCount + 1
    app.refresh()
  end
  
  local function undoPreviewTransactions()
    for _ = 1, previewTxCount do
      app.undo()
    end
    previewTxCount = 0
    app.refresh()
  end
  
  local function restoreOriginals()
    for i, idx in ipairs(selectedIdxs) do
      pal:setColor(idx, originals[i])
    end
    app.refresh()
  end
  
  -- ─────────────────────────────────────────────
  -- Load saved presets
  -- ─────────────────────────────────────────────
  
  local savedPresets = loadPresetsFile()  -- { name = { settings table }, ... }
  
  local NONE_LABEL = "None"
  
  local function getPresetOptions()
    local names = presetNames(savedPresets)
    local opts = { NONE_LABEL }
    for _, n in ipairs(names) do table.insert(opts, n) end
    return opts
  end
  
  -- ─────────────────────────────────────────────
  -- Build dialog
  -- ─────────────────────────────────────────────
  
  local closed = false
  local dlg = Dialog{
    title = "Hue Shifted Color Ramp - v." .. VERSION,
    onclose = function()
      if not closed then
        undoPreviewTransactions()
      end
    end
  }
  
  local function onChange(fromPreset)
    if state.preview then applyRamp() end
    if not fromPreset then
      dlg:modify{ id = "presetList", option = NONE_LABEL }
    end
    dlg:repaint()
  end
  
  -- For properties not included in presets (base color, counts):
  -- apply and repaint but don't touch the preset dropdown
  local function onChangeKeepPreset()
    if state.preview then applyRamp() end
    dlg:repaint()
  end
  
  local EASING_LABELS = { "Linear", "Ease In", "Ease Out", "Ease Both" }
  local EASING_KEYS   = { "linear", "ease-in", "ease-out", "ease-both" }
  local function easingKey(label)
    for i, l in ipairs(EASING_LABELS) do
      if l == label then return EASING_KEYS[i] end
    end
    return "linear"
  end
  local function easingLabel(key)
    for i, k in ipairs(EASING_KEYS) do
      if k == key then return EASING_LABELS[i] end
    end
    return "Linear"
  end
  
  -- Apply a preset table to state and refresh all dialog widgets
  local function applyPreset(p)
    state.highlightRange     = p.highlightRange     or DEFAULTS.highlightRange
    state.shadowRange        = p.shadowRange        or DEFAULTS.shadowRange
    state.highlightShift     = p.highlightShift     or DEFAULTS.highlightShift
    state.shadowShift        = p.shadowShift        or DEFAULTS.shadowShift
    state.highlightEasing    = p.highlightEasing    or DEFAULTS.highlightEasing
    state.shadowEasing       = p.shadowEasing       or DEFAULTS.shadowEasing
    state.lightingIdx        = p.lightingIdx        or DEFAULTS.lightingIdx
    state.customHighlightHue = p.customHighlightHue or DEFAULTS.customHighlightHue
    state.customShadowHue    = p.customShadowHue    or DEFAULTS.customShadowHue
    state.darkToLight        = p.darkToLight ~= nil and p.darkToLight or DEFAULTS.darkToLight
  
    local isCustom = (state.lightingIdx == 5)
  
    dlg:modify{ id = "highlightRange",     value  = state.highlightRange }
    dlg:modify{ id = "shadowRange",        value  = state.shadowRange }
    dlg:modify{ id = "highlightShift",     value  = state.highlightShift }
    dlg:modify{ id = "shadowShift",        value  = state.shadowShift }
    dlg:modify{ id = "highlightEasing",    option = easingLabel(state.highlightEasing) }
    dlg:modify{ id = "shadowEasing",       option = easingLabel(state.shadowEasing) }
    dlg:modify{ id = "lightingMode",       option = LIGHTING_LABELS[state.lightingIdx] }
    dlg:modify{ id = "lightingHint1",      text   = LIGHTING_HINTS[state.lightingIdx][1] }
    dlg:modify{ id = "lightingHint2",      text   = LIGHTING_HINTS[state.lightingIdx][2] }
    dlg:modify{ id = "customHighlightHue", value  = state.customHighlightHue, visible = isCustom }
    dlg:modify{ id = "customShadowHue",    value  = state.customShadowHue,    visible = isCustom }
    dlg:modify{ id = "paletteOrder",       option = state.darkToLight and "Dark to Light" or "Light to Dark" }
  
    onChange(true)
  end
  
  -- Capture current state into a plain table for saving
  local function stateToPreset()
    return {
      highlightRange     = state.highlightRange,
      shadowRange        = state.shadowRange,
      highlightShift     = state.highlightShift,
      shadowShift        = state.shadowShift,
      highlightEasing    = state.highlightEasing,
      shadowEasing       = state.shadowEasing,
      lightingIdx        = state.lightingIdx,
      customHighlightHue = state.customHighlightHue,
      customShadowHue    = state.customShadowHue,
      darkToLight        = state.darkToLight,
    }
  end
  
  -- ── Presets ──────────────────────────────────
  
  dlg:separator{ text = "Presets" }
  
  dlg:combobox{
    id      = "presetList",
    label   = "Preset",
    options = getPresetOptions(),
    option  = NONE_LABEL,
    onchange = function()
      local name = dlg.data.presetList
      if name == NONE_LABEL then return end
      local p = savedPresets[name]
      if p then applyPreset(p) end
      -- applyPreset calls onChange(true), so dropdown stays on this preset
    end
  }
  
  dlg:button{
    id   = "presetSave",
    text = "Save Preset",
    onclick = function()
      -- Open a small sub-dialog to get the preset name
      local saveDlg = Dialog("Save Preset")
      saveDlg:entry{ id = "name", label = "Name", text = "" }
      saveDlg:button{ id = "cancel", text = "Cancel" }
      saveDlg:button{ id = "save",   text = "Save" }
      saveDlg:show{ wait = true }
      if not saveDlg.data.save then return end
      local name = saveDlg.data.name
      if not name or name == "" then
        app.alert("Please enter a preset name.")
        return
      end
      savedPresets[name] = stateToPreset()
      savePresetsFile(savedPresets)
      local opts = getPresetOptions()
      dlg:modify{ id = "presetList", options = opts, option = name }
    end
  }
  
  dlg:button{
    id   = "presetDelete",
    text = "Delete",
    onclick = function()
      local name = dlg.data.presetList
      if name == NONE_LABEL then return end
      savedPresets[name] = nil
      savePresetsFile(savedPresets)
      local opts = getPresetOptions()
      dlg:modify{ id = "presetList", options = opts, option = NONE_LABEL }
    end
  }
  
  -- ── Base Color ───────────────────────────────
  
  dlg:separator{ text = "Base Color" }
  dlg:color{
    id = "baseColor", label = "Color", color = defaultBase,
    onchange = function()
      state.baseColor = dlg.data.baseColor
      onChangeKeepPreset()
    end
  }
  
  -- ── Lighting ─────────────────────────────────
  
  dlg:separator{ text = "Lighting" }
  dlg:combobox{
    id = "lightingMode", label = "Mode",
    options = LIGHTING_LABELS,
    option  = LIGHTING_LABELS[1],
    onchange = function()
      for i, lbl in ipairs(LIGHTING_LABELS) do
        if lbl == dlg.data.lightingMode then
          state.lightingIdx = i
          break
        end
      end
      local isCustom = (state.lightingIdx == 5)
      dlg:modify{ id = "customHighlightHue", visible = isCustom }
      dlg:modify{ id = "customShadowHue",    visible = isCustom }
      dlg:modify{ id = "lightingHint1", text = LIGHTING_HINTS[state.lightingIdx][1] }
      dlg:modify{ id = "lightingHint2", text = LIGHTING_HINTS[state.lightingIdx][2] }
      onChange()
    end
  }
  dlg:label{ id = "lightingHint1", label = " ", text = LIGHTING_HINTS[1][1] }
  dlg:label{ id = "lightingHint2", label = " ", text = LIGHTING_HINTS[1][2] }
  
  -- ── Highlights ───────────────────────────────
  
  dlg:separator{ text = "Highlights" }
  dlg:slider{
    id = "highlightCount", label = "Highlight Count",
    min = 0, max = available, value = DEFAULTS.highlightCount,
    onchange = function()
      state.highlightCount = dlg.data.highlightCount
      state.shadowCount    = available - state.highlightCount
      dlg:modify{ id = "shadowCount", value = state.shadowCount }
      onChangeKeepPreset()
    end
  }
  dlg:slider{
    id = "highlightRange", label = "Range",
    min = 5, max = 50, value = DEFAULTS.highlightRange,
    onchange = function()
      state.highlightRange = dlg.data.highlightRange
      onChange()
    end
  }
  dlg:slider{
    id = "customHighlightHue", label = "Target Hue",
    min = 0, max = 360, value = DEFAULTS.customHighlightHue,
    visible = false,
    onchange = function()
      state.customHighlightHue = dlg.data.customHighlightHue
      onChange()
    end
  }
  dlg:slider{
    id = "highlightShift", label = "Hue Shift %",
    min = 0, max = 100, value = DEFAULTS.highlightShift,
    onchange = function()
      state.highlightShift = dlg.data.highlightShift
      onChange()
    end
  }
  dlg:combobox{
    id = "highlightEasing", label = "Easing",
    options = EASING_LABELS, option = "Linear",
    onchange = function()
      state.highlightEasing = easingKey(dlg.data.highlightEasing)
      onChange()
    end
  }
  
  -- ── Shadows ──────────────────────────────────
  
  dlg:separator{ text = "Shadows" }
  dlg:slider{
    id = "shadowCount", label = "Shadow Count",
    min = 0, max = available, value = DEFAULTS.shadowCount,
    onchange = function()
      state.shadowCount    = dlg.data.shadowCount
      state.highlightCount = available - state.shadowCount
      dlg:modify{ id = "highlightCount", value = state.highlightCount }
      onChangeKeepPreset()
    end
  }
  dlg:slider{
    id = "shadowRange", label = "Range",
    min = 5, max = 50, value = DEFAULTS.shadowRange,
    onchange = function()
      state.shadowRange = dlg.data.shadowRange
      onChange()
    end
  }
  dlg:slider{
    id = "customShadowHue", label = "Target Hue",
    min = 0, max = 360, value = DEFAULTS.customShadowHue,
    visible = false,
    onchange = function()
      state.customShadowHue = dlg.data.customShadowHue
      onChange()
    end
  }
  dlg:slider{
    id = "shadowShift", label = "Hue Shift %",
    min = 0, max = 100, value = DEFAULTS.shadowShift,
    onchange = function()
      state.shadowShift = dlg.data.shadowShift
      onChange()
    end
  }
  dlg:combobox{
    id = "shadowEasing", label = "Easing",
    options = EASING_LABELS, option = "Linear",
    onchange = function()
      state.shadowEasing = easingKey(dlg.data.shadowEasing)
      onChange()
    end
  }
  
  -- ── Color Space ──────────────────────────────
  
  dlg:separator{ text = "Color Space" }
  dlg:canvas{
    id = "viz", width = CW, height = CH,
    onpaint = function(ev)
      ev.context:drawImage(buildVizImage(state), 0, 0)
    end
  }
  
  -- ── Footer ───────────────────────────────────
  
  dlg:separator()
  
  dlg:combobox{
    id = "paletteOrder", label = "Palette Order",
    options = { "Dark to Light", "Light to Dark" },
    option  = "Dark to Light",
    onchange = function()
      state.darkToLight = (dlg.data.paletteOrder == "Dark to Light")
      onChange()
    end
  }
  
  dlg:check{
    id = "preview", label = "Preview", selected = true,
    onclick = function()
      state.preview = dlg.data.preview
      if state.preview then applyRamp() else restoreOriginals() end
    end
  }
  
  dlg:button{
    id = "reset", text = "Reset",
    onclick = function()
      state.highlightCount     = DEFAULTS.highlightCount
      state.shadowCount        = DEFAULTS.shadowCount
      state.highlightRange     = DEFAULTS.highlightRange
      state.shadowRange        = DEFAULTS.shadowRange
      state.highlightShift     = DEFAULTS.highlightShift
      state.shadowShift        = DEFAULTS.shadowShift
      state.highlightEasing    = DEFAULTS.highlightEasing
      state.shadowEasing       = DEFAULTS.shadowEasing
      state.lightingIdx        = DEFAULTS.lightingIdx
      state.customHighlightHue = DEFAULTS.customHighlightHue
      state.customShadowHue    = DEFAULTS.customShadowHue
      state.darkToLight        = DEFAULTS.darkToLight
  
      dlg:modify{ id = "highlightCount",     value  = DEFAULTS.highlightCount }
      dlg:modify{ id = "shadowCount",        value  = DEFAULTS.shadowCount }
      dlg:modify{ id = "highlightRange",     value  = DEFAULTS.highlightRange }
      dlg:modify{ id = "shadowRange",        value  = DEFAULTS.shadowRange }
      dlg:modify{ id = "highlightShift",     value  = DEFAULTS.highlightShift }
      dlg:modify{ id = "shadowShift",        value  = DEFAULTS.shadowShift }
      dlg:modify{ id = "highlightEasing",    option = "Linear" }
      dlg:modify{ id = "shadowEasing",       option = "Linear" }
      dlg:modify{ id = "lightingMode",       option = LIGHTING_LABELS[1] }
      dlg:modify{ id = "lightingHint1",      text   = LIGHTING_HINTS[1][1] }
      dlg:modify{ id = "lightingHint2",      text   = LIGHTING_HINTS[1][2] }
      dlg:modify{ id = "paletteOrder",       option = "Dark to Light" }
      dlg:modify{ id = "customHighlightHue", value  = DEFAULTS.customHighlightHue, visible = false }
      dlg:modify{ id = "customShadowHue",    value  = DEFAULTS.customShadowHue,    visible = false }
  
      onChange()
    end
  }
  dlg:button{
    id = "cancel", text = "Cancel",
    onclick = function()
      closed = true
      undoPreviewTransactions()
      dlg:close()
    end
  }
  dlg:button{
    id = "ok", text = "OK",
    onclick = function()
      closed = true
      undoPreviewTransactions()
      app.transaction("Hue Shifted Ramp", function()
        local ramp = generateRamp(state)
        local n = #ramp
        for i, idx in ipairs(selectedIdxs) do
          local src = state.darkToLight and ramp[i] or ramp[n + 1 - i]
          if src then pal:setColor(idx, src) end
        end
      end)
      app.refresh()
      dlg:close()
    end
  }
  
  applyRamp()  -- counted in previewTxCount
  dlg:show{ wait = true }
    end,
    onenabled = function()
      return app.sprite ~= nil
    end
  }
end

function exit(plugin)
end
