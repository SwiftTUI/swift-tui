// dist/src/WebHostTerminalStyle.js
var defaultPalette = {
  foreground: "#eceff4",
  background: "#1e222a",
  cursor: "#56b6c2",
  selectionBackground: "#2e3440",
  selectionForeground: "#eceff4",
  ansi: {
    black: "#20242c",
    red: "#e05757",
    green: "#61c67b",
    yellow: "#ebb33c",
    blue: "#5ba3ff",
    magenta: "#b46eff",
    cyan: "#56b6c2",
    white: "#eceff4",
    brightBlack: "#8c92ac",
    brightRed: "#ff7b72",
    brightGreen: "#7ee787",
    brightYellow: "#f2cc60",
    brightBlue: "#79c0ff",
    brightMagenta: "#d2a8ff",
    brightCyan: "#7de2d1",
    brightWhite: "#ffffff"
  }
}, defaultTheme = {
  foreground: "#eceff4",
  background: "#1e222a",
  tint: "#56b6c2",
  separator: "#4c566a",
  selection: "#2e3440",
  placeholder: "#8c92ac",
  link: "#5ba3ff",
  fill: "#2b303b",
  windowBackground: "#15181e",
  success: "#61c67b",
  warning: "#ebb33c",
  danger: "#e05757",
  info: "#56b6c2",
  muted: "#8c92ac"
};
function normalizeWebHostTerminalStyle(style = {}) {
  let palette = normalizePalette(style.palette, defaultPalette), theme = normalizeTheme(style.theme, palette, defaultTheme);
  return {
    fontSize: normalizeFontSize(style.fontSize ?? 14),
    fontFamily: style.fontFamily ?? '"SFMono-Regular", "SF Mono", "Menlo", "Monaco", "Consolas", "Liberation Mono", monospace',
    cursorStyle: style.cursorStyle ?? "block",
    cursorBlink: style.cursorBlink ?? !1,
    backgroundOpacity: normalizeOpacity(style.backgroundOpacity ?? 1),
    ...style.reduceMotion === void 0 ? {} : { reduceMotion: style.reduceMotion },
    ...style.contrast === void 0 ? {} : { contrast: style.contrast },
    ...style.differentiateWithoutColor === void 0 ? {} : { differentiateWithoutColor: style.differentiateWithoutColor },
    ...style.reduceTransparency === void 0 ? {} : { reduceTransparency: style.reduceTransparency },
    ...style.accessibilityPalette === void 0 ? {} : { accessibilityPalette: style.accessibilityPalette },
    palette,
    theme
  };
}
function mergeWebHostTerminalStyle(base, patch) {
  let resolvedBase = normalizeWebHostTerminalStyle(base);
  return normalizeWebHostTerminalStyle({
    ...resolvedBase,
    ...patch,
    palette: mergePalette(resolvedBase.palette, patch.palette),
    theme: patch.theme ? {
      ...resolvedBase.theme,
      ...patch.theme
    } : resolvedBase.theme
  });
}
function resolveWebHostAccessibilityPreferences(style) {
  let media = (query) => globalThis.matchMedia?.(query).matches, forced = media("(forced-colors: active)"), contrast = media("(prefers-contrast: more)") || forced ? "increased" : media("(prefers-contrast: less)") ? "standard" : void 0;
  return {
    reduceMotion: style.reduceMotion ?? media("(prefers-reduced-motion: reduce)"),
    contrast: style.contrast ?? contrast,
    differentiateWithoutColor: style.differentiateWithoutColor ?? (forced ? !0 : void 0),
    reduceTransparency: style.reduceTransparency ?? media("(prefers-reduced-transparency: reduce)"),
    accessibilityPalette: style.accessibilityPalette
  };
}
function resolveWebHostTerminalRenderStyle(style) {
  let normalized = normalizeWebHostTerminalStyle(style), preferences = resolveWebHostAccessibilityPreferences(normalized), reduceMotion = preferences.reduceMotion;
  return {
    ...reduceMotion === void 0 ? {} : { reduceMotion: reduceMotion ? "true" : "false" },
    ...preferences.contrast === void 0 ? {} : { contrast: preferences.contrast },
    ...preferences.differentiateWithoutColor === void 0 ? {} : { differentiateWithoutColor: preferences.differentiateWithoutColor ? "true" : "false" },
    ...preferences.reduceTransparency === void 0 ? {} : { reduceTransparency: preferences.reduceTransparency ? "true" : "false" },
    ...preferences.accessibilityPalette === void 0 ? {} : { accessibilityPalette: preferences.accessibilityPalette },
    appearance: {
      foregroundColor: normalized.theme.foreground,
      backgroundColor: normalized.theme.background,
      tintColor: normalized.theme.tint,
      palette: paletteToIndexedMap(normalized.palette.ansi),
      colorSchemeContrast: preferences.contrast ?? (contrastRatio(normalized.theme.foreground, normalized.theme.background) >= 7 ? "increased" : "standard"),
      source: "override"
    },
    theme: { ...normalized.theme }
  };
}
function encodeWebHostTerminalRenderStyleBase64(style) {
  return encodeBase64(JSON.stringify(resolveWebHostTerminalRenderStyle(style)));
}
function webTUITerminalBackgroundColor(style) {
  let normalized = normalizeWebHostTerminalStyle(style);
  return hexToRgba(normalized.theme.background, resolveWebHostAccessibilityPreferences(normalized).reduceTransparency ? 1 : normalized.backgroundOpacity);
}
function applyWebHostTerminalStyle(element, style) {
  let normalized = normalizeWebHostTerminalStyle(style);
  element.style.fontFamily = normalized.fontFamily, element.style.fontSize = `${normalized.fontSize}px`, element.style.background = webTUITerminalBackgroundColor(normalized), element.style.color = normalized.theme.foreground;
}
function normalizePalette(input, defaults) {
  return {
    foreground: normalizeHexColor(input?.foreground ?? defaults.foreground),
    background: normalizeHexColor(input?.background ?? defaults.background),
    cursor: normalizeHexColor(input?.cursor ?? defaults.cursor),
    selectionBackground: normalizeHexColor(input?.selectionBackground ?? defaults.selectionBackground),
    selectionForeground: normalizeHexColor(input?.selectionForeground ?? defaults.selectionForeground),
    ansi: normalizeANSI(input?.ansi, defaults.ansi)
  };
}
function mergePalette(base, patch) {
  if (!patch)
    return base;
  return {
    ...base,
    ...patch,
    ansi: patch.ansi ? {
      ...base.ansi,
      ...patch.ansi
    } : base.ansi
  };
}
function normalizeANSI(input, defaults) {
  return {
    black: normalizeHexColor(input?.black ?? defaults.black),
    red: normalizeHexColor(input?.red ?? defaults.red),
    green: normalizeHexColor(input?.green ?? defaults.green),
    yellow: normalizeHexColor(input?.yellow ?? defaults.yellow),
    blue: normalizeHexColor(input?.blue ?? defaults.blue),
    magenta: normalizeHexColor(input?.magenta ?? defaults.magenta),
    cyan: normalizeHexColor(input?.cyan ?? defaults.cyan),
    white: normalizeHexColor(input?.white ?? defaults.white),
    brightBlack: normalizeHexColor(input?.brightBlack ?? defaults.brightBlack),
    brightRed: normalizeHexColor(input?.brightRed ?? defaults.brightRed),
    brightGreen: normalizeHexColor(input?.brightGreen ?? defaults.brightGreen),
    brightYellow: normalizeHexColor(input?.brightYellow ?? defaults.brightYellow),
    brightBlue: normalizeHexColor(input?.brightBlue ?? defaults.brightBlue),
    brightMagenta: normalizeHexColor(input?.brightMagenta ?? defaults.brightMagenta),
    brightCyan: normalizeHexColor(input?.brightCyan ?? defaults.brightCyan),
    brightWhite: normalizeHexColor(input?.brightWhite ?? defaults.brightWhite)
  };
}
function normalizeTheme(input, palette, defaults) {
  let derived = themeFromPalette(palette, defaults);
  return {
    foreground: normalizeHexColor(input?.foreground ?? derived.foreground),
    background: normalizeHexColor(input?.background ?? derived.background),
    tint: normalizeHexColor(input?.tint ?? derived.tint),
    separator: normalizeHexColor(input?.separator ?? derived.separator),
    selection: normalizeHexColor(input?.selection ?? derived.selection),
    placeholder: normalizeHexColor(input?.placeholder ?? derived.placeholder),
    link: normalizeHexColor(input?.link ?? derived.link),
    fill: normalizeHexColor(input?.fill ?? derived.fill),
    windowBackground: normalizeHexColor(input?.windowBackground ?? derived.windowBackground),
    success: normalizeHexColor(input?.success ?? derived.success),
    warning: normalizeHexColor(input?.warning ?? derived.warning),
    danger: normalizeHexColor(input?.danger ?? derived.danger),
    info: normalizeHexColor(input?.info ?? derived.info),
    muted: normalizeHexColor(input?.muted ?? derived.muted)
  };
}
function themeFromPalette(palette, defaults) {
  return {
    foreground: palette.foreground,
    background: palette.background,
    tint: palette.cursor,
    separator: palette.ansi.brightBlack,
    selection: palette.selectionBackground,
    placeholder: palette.ansi.brightBlack,
    link: palette.ansi.blue,
    fill: defaults.fill,
    windowBackground: palette.background,
    success: palette.ansi.green,
    warning: palette.ansi.yellow,
    danger: palette.ansi.red,
    info: palette.ansi.cyan,
    muted: palette.ansi.brightBlack
  };
}
function paletteToIndexedMap(ansi) {
  return {
    0: ansi.black,
    1: ansi.red,
    2: ansi.green,
    3: ansi.yellow,
    4: ansi.blue,
    5: ansi.magenta,
    6: ansi.cyan,
    7: ansi.white,
    8: ansi.brightBlack,
    9: ansi.brightRed,
    10: ansi.brightGreen,
    11: ansi.brightYellow,
    12: ansi.brightBlue,
    13: ansi.brightMagenta,
    14: ansi.brightCyan,
    15: ansi.brightWhite
  };
}
function normalizeFontSize(fontSize) {
  return Number.isFinite(fontSize) && fontSize > 0 ? fontSize : 14;
}
function normalizeOpacity(opacity) {
  if (!Number.isFinite(opacity))
    return 1;
  return Math.min(1, Math.max(0, opacity));
}
function normalizeHexColor(value) {
  let trimmed = value.trim(), normalized = trimmed.startsWith("#") ? trimmed : `#${trimmed}`;
  if (!/^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(normalized))
    throw Error(`Invalid hex color: ${value}`);
  return normalized.toLowerCase();
}
function hexToRgba(color, opacity) {
  let normalized = normalizeHexColor(color), alpha = normalizeOpacity(opacity), channels = parseHexColor(normalized);
  if (!channels)
    return normalized;
  let finalAlpha = Math.round(channels.alpha * alpha * 1000) / 1000;
  return `rgba(${channels.red}, ${channels.green}, ${channels.blue}, ${finalAlpha})`;
}
function parseHexColor(color) {
  let hex = color.startsWith("#") ? color.slice(1) : color, normalized = hex.length === 3 || hex.length === 4 ? hex.split("").map((ch) => ch + ch).join("") : hex;
  if (normalized.length !== 6 && normalized.length !== 8)
    return;
  return {
    red: Number.parseInt(normalized.slice(0, 2), 16),
    green: Number.parseInt(normalized.slice(2, 4), 16),
    blue: Number.parseInt(normalized.slice(4, 6), 16),
    alpha: normalized.length === 8 ? Number.parseInt(normalized.slice(6, 8), 16) / 255 : 1
  };
}
function contrastRatio(foreground, background) {
  let fg = relativeLuminance(foreground), bg = relativeLuminance(background), lighter = Math.max(fg, bg), darker = Math.min(fg, bg);
  return (lighter + 0.05) / (darker + 0.05);
}
function relativeLuminance(color) {
  let channels = parseHexColor(normalizeHexColor(color));
  if (!channels)
    return 0;
  let toLinear = (channel) => {
    let value = channel / 255;
    return value <= 0.03928 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4;
  };
  return 0.2126 * toLinear(channels.red) + 0.7152 * toLinear(channels.green) + 0.0722 * toLinear(channels.blue);
}
function encodeBase64(value) {
  if (typeof btoa === "function") {
    let bytes = (/* @__PURE__ */ new TextEncoder()).encode(value), binary = "";
    for (let byte of bytes)
      binary += String.fromCharCode(byte);
    return btoa(binary);
  }
  return Buffer.from(value, "utf8").toString("base64");
}

// dist/src/WebHostAccessibilitySettings.js
var palettes = [
  "standard",
  "monochrome",
  "protanopia",
  "deuteranopia",
  "tritanopia"
], booleanKeys = [
  "reduceMotion",
  "differentiateWithoutColor",
  "reduceTransparency"
];
function readWebHostAccessibilityPreferences() {
  try {
    let value = JSON.parse(globalThis.sessionStorage?.getItem("swifttui.accessibility.preferences.v1") ?? "{}");
    if (!value || typeof value !== "object")
      return {};
    let result = {};
    for (let key of booleanKeys) {
      let candidate = value[key];
      if (typeof candidate === "boolean")
        result[key] = candidate;
    }
    let contrast = value.contrast;
    if (contrast === "standard" || contrast === "increased")
      result.contrast = contrast;
    let palette = value.accessibilityPalette;
    if (palettes.some((candidate) => candidate === palette))
      result.accessibilityPalette = palette;
    return result;
  } catch {
    return {};
  }
}
function createWebHostAccessibilitySettings(document2, initial, changed) {
  let details = document2.createElement("details");
  details.className = "webhost-accessibility-settings", Object.assign(details.style, {
    flex: "0 0 auto",
    color: "CanvasText",
    background: "Canvas",
    font: "14px system-ui",
    padding: "4px 8px",
    boxSizing: "border-box"
  });
  let summary = document2.createElement("summary");
  summary.textContent = "Accessibility settings", details.append(summary);
  let fields = document2.createElement("div");
  Object.assign(fields.style, {
    display: "flex",
    flexWrap: "wrap",
    gap: "8px",
    padding: "8px 0"
  }), details.append(fields);
  let selectors = /* @__PURE__ */ new Map, definitions = [
    [
      "reduceMotion",
      "Reduce motion",
      [
        "auto",
        "on",
        "off"
      ]
    ],
    [
      "contrast",
      "Contrast",
      [
        "auto",
        "increased",
        "standard"
      ]
    ],
    [
      "differentiateWithoutColor",
      "Differentiate without color",
      [
        "auto",
        "on",
        "off"
      ]
    ],
    [
      "reduceTransparency",
      "Reduce transparency",
      [
        "auto",
        "on",
        "off"
      ]
    ],
    [
      "accessibilityPalette",
      "Palette",
      ["auto", ...palettes]
    ]
  ], read = () => {
    let result = {};
    for (let key of booleanKeys) {
      let value = selectors.get(key)?.value ?? "auto";
      result[key] = value === "auto" ? void 0 : value === "on";
    }
    let contrast = selectors.get("contrast")?.value ?? "auto";
    result.contrast = contrast === "auto" ? void 0 : contrast;
    let palette = selectors.get("accessibilityPalette")?.value ?? "auto";
    return result.accessibilityPalette = palette === "auto" ? void 0 : palette, result;
  }, commit = () => {
    let preferences = read();
    try {
      globalThis.sessionStorage?.setItem("swifttui.accessibility.preferences.v1", JSON.stringify(preferences));
    } catch {}
    changed(preferences);
  };
  for (let [key, title, values] of definitions) {
    let label = document2.createElement("label");
    label.append(document2.createTextNode(`${title} `));
    let select = document2.createElement("select");
    for (let value of values) {
      let option = document2.createElement("option");
      option.value = value, option.textContent = value === "auto" ? "Use system setting" : value.charAt(0).toUpperCase() + value.slice(1), select.append(option);
    }
    select.addEventListener("change", commit), selectors.set(key, select), label.append(select), fields.append(label);
  }
  let reset = document2.createElement("button");
  reset.type = "button", reset.textContent = "Use system settings", reset.addEventListener("click", () => {
    for (let select of selectors.values())
      select.value = "auto";
    commit();
  }), fields.append(reset);
  let update = (preferences) => {
    for (let [key, select] of selectors) {
      let value = preferences[key];
      select.value = value === void 0 ? "auto" : typeof value === "boolean" ? value ? "on" : "off" : value;
    }
  };
  return update(initial), {
    element: details,
    update
  };
}

// dist/src/DiagnosticText.js
var maximumDiagnosticText = 16384;
function diagnosticText(value, limit = 16384) {
  if (typeof value !== "string")
    return "";
  return value.slice(0, limit).replace(/\b(?:https?|wss?|file|blob|data|ftp):\S*/gi, "<url>").replace(/(^|[^:])\/\/\S+/g, "$1<url>").replace(/[?#]\S*/g, "").slice(0, limit);
}

// dist/src/WebHostSceneManifest.js
function normalizeWebHostSceneManifest(source) {
  let scenes = normalizeSceneDescriptors(source);
  if (scenes.length === 0)
    throw Error("scene manifest must contain at least one scene");
  let ids = /* @__PURE__ */ new Set;
  for (let scene of scenes) {
    if (ids.has(scene.id))
      throw Error(`duplicate scene id: ${scene.id}`);
    ids.add(scene.id);
  }
  let catalog = isObject(source) && !Array.isArray(source) ? source : {}, explicit = [catalog.defaultSceneId, catalog.defaultSceneID].filter((id) => id !== void 0 && id !== null);
  if (explicit.some((id) => typeof id !== "string" || !ids.has(id)))
    throw Error("default scene must name an existing scene");
  if (explicit.length === 2 && explicit[0] !== explicit[1])
    throw Error("conflicting defaultSceneId and defaultSceneID");
  let flagged = scenes.filter((scene) => scene.isDefault);
  if (!explicit.length && flagged.length > 1)
    throw Error("multiple default scenes require an explicit defaultSceneId");
  let defaultSceneId = explicit[0] ?? flagged[0]?.id ?? scenes[0].id;
  return {
    defaultSceneId,
    scenes: scenes.map((scene) => ({
      ...scene,
      isDefault: scene.id === defaultSceneId
    }))
  };
}
async function loadWebHostSceneManifest(source) {
  if (Array.isArray(source) || isSceneManifest(source))
    return normalizeWebHostSceneManifest(source);
  if (source instanceof URL)
    return loadWebHostSceneManifestFromResponse(await fetch(source));
  if (source instanceof Request)
    return loadWebHostSceneManifestFromResponse(await fetch(source));
  if (source instanceof Response)
    return loadWebHostSceneManifestFromResponse(source);
  if (typeof source === "string") {
    let trimmed = source.trim();
    if (trimmed.startsWith("{") || trimmed.startsWith("["))
      return normalizeWebHostSceneManifest(JSON.parse(trimmed));
    return loadWebHostSceneManifest(new URL(source, import.meta.url));
  }
  return normalizeWebHostSceneManifest(source);
}
function normalizeSceneDescriptors(source) {
  if (Array.isArray(source))
    return source.map(normalizeDescriptor);
  if (isSceneManifest(source))
    return source.scenes.map(normalizeDescriptor);
  if (isObject(source) && Array.isArray(source.scenes))
    return (source.scenes ?? []).map(normalizeDescriptor);
  throw Error("scene manifest must be an array or an object with scenes");
}
function normalizeDescriptor(value, index) {
  if (!isObject(value))
    throw Error(`scene descriptor at index ${index ?? 0} must be an object`);
  let id = value.id;
  if (typeof id !== "string" || !id.trim())
    throw Error(`scene descriptor at index ${index ?? 0} is missing an id`);
  let titleValue = value.title, isDefaultValue = value.isDefault === void 0 ? !1 : value.isDefault;
  if (typeof isDefaultValue !== "boolean")
    throw Error(`scene ${id} isDefault must be boolean`);
  return {
    id,
    title: typeof titleValue === "string" && titleValue.trim().length > 0 ? titleValue.trim() : void 0,
    isDefault: isDefaultValue
  };
}
function isSceneManifest(value) {
  return isObject(value) && typeof value.defaultSceneId === "string" && Array.isArray(value.scenes);
}
function isObject(value) {
  return typeof value === "object" && value !== null;
}
async function loadWebHostSceneManifestFromResponse(response) {
  if (!response.ok)
    throw Error(`failed to load scene manifest: ${response.status} ${response.statusText}`);
  return normalizeWebHostSceneManifest(await response.json());
}

// dist/src/HostContract.generated.js
var RECORD_BYTES = 4194304, GRID_DIMENSION = 1024, GRID_CELLS = 65536, IMAGES = 1024, METADATA_ENTRIES = 65536, STYLE_BYTES = 1024, EDITING_TEXT_BYTES = 1048576;
var RESULT_TOKENS = [
  "accepted",
  "disabled",
  "invalidValue",
  "outOfScope",
  "staleTarget",
  "unsupported"
], EDITING_KEY_TOKENS = [
  "arrowDown",
  "arrowLeft",
  "arrowRight",
  "arrowUp",
  "backspace",
  "character",
  "delete",
  "end",
  "escape",
  "f1",
  "f10",
  "f11",
  "f12",
  "f13",
  "f14",
  "f15",
  "f16",
  "f17",
  "f18",
  "f19",
  "f2",
  "f20",
  "f21",
  "f22",
  "f23",
  "f24",
  "f3",
  "f4",
  "f5",
  "f6",
  "f7",
  "f8",
  "f9",
  "home",
  "insert",
  "pageDown",
  "pageUp",
  "return",
  "space",
  "tab"
], CLIPBOARD_OPERATION_TOKENS = [
  "copy",
  "cut",
  "read"
], EDITING_CAPTURE_FIELDS = [
  "character",
  "key",
  "modifiers"
], EDITING_CLIPBOARD_FIELDS = [
  "id",
  "operation",
  "text"
];
function normalizeWireUInt64(value) {
  if (typeof value !== "string" || value.length < 1 || value.length > 20)
    return;
  for (let i = 0;i < value.length; i++) {
    let digit = value.charCodeAt(i);
    if (digit < 48 || digit > 57)
      return;
  }
  let start = 0;
  while (start + 1 < value.length && value.charCodeAt(start) === 48)
    start++;
  let canonical = start === 0 ? value : value.slice(start);
  if (canonical.length === 20 && canonical > "18446744073709551615")
    return;
  return canonical;
}

// dist/src/HostWireBudget.js
var HOST_WIRE_MAX_RECORD_BYTES = RECORD_BYTES, HOST_WIRE_MAX_GRID_DIMENSION = GRID_DIMENSION, HOST_WIRE_MAX_GRID_CELLS = GRID_CELLS, HOST_WIRE_MAX_IMAGES = IMAGES, HOST_WIRE_MAX_METADATA_ENTRIES = METADATA_ENTRIES, HOST_WIRE_MAX_CELL_TEXT_BYTES = 256, HOST_WIRE_MAX_STYLE_BYTES = STYLE_BYTES, HOST_WIRE_MAX_JSON_DEPTH = 32;
function utf8ByteLength(text, limit) {
  let bytes = text.length;
  if (bytes > limit)
    return 1 / 0;
  for (let index = 0;index < text.length; index++) {
    let code = text.charCodeAt(index);
    if (code <= 127)
      continue;
    if (code <= 2047)
      bytes++;
    else {
      if (code >= 55296 && code <= 56319) {
        let next = text.charCodeAt(index + 1);
        if (next >= 56320 && next <= 57343)
          index++;
      }
      bytes += 2;
    }
    if (bytes > limit)
      return 1 / 0;
  }
  return bytes;
}
function fitsUTF8(text, limit) {
  return utf8ByteLength(text, limit) <= limit;
}
function fitsWireGrid(width, height) {
  return Number.isInteger(width) && Number.isInteger(height) && width >= 0 && height >= 0 && width <= HOST_WIRE_MAX_GRID_DIMENSION && height <= HOST_WIRE_MAX_GRID_DIMENSION && width * height <= HOST_WIRE_MAX_GRID_CELLS;
}
function wireStyleLimit(width, height) {
  return Math.max(1024, width * height + 1);
}
function fitsStyleContent(style) {
  if (style === null || typeof style !== "object" && typeof style !== "string")
    return HOST_WIRE_MAX_STYLE_BYTES >= 8;
  let remaining = HOST_WIRE_MAX_STYLE_BYTES, chargeString = (text) => {
    for (let scalar of text) {
      let code = scalar.codePointAt(0);
      if (remaining -= code <= 127 ? 1 : code <= 2047 ? 2 : code <= 65535 ? 3 : 4, remaining < 0)
        return !1;
    }
    return !0;
  }, visit = (value) => {
    if (remaining -= 8, remaining < 0)
      return !1;
    if (typeof value === "string")
      return chargeString(value);
    if (Array.isArray(value))
      return value.every(visit);
    if (value !== null && typeof value === "object")
      return Object.entries(value).every(([key, item]) => chargeString(key) && visit(item));
    return !0;
  };
  return visit(style);
}
function fitsHostWireBudget(frame) {
  let { width, height } = frame;
  if (!fitsWireGrid(width, height))
    return !1;
  let styleCount = frame.styles.length + (frame.stylesBase ?? 0);
  if (styleCount > wireStyleLimit(width, height))
    return !1;
  if (!frame.styles.every(fitsStyleContent))
    return !1;
  if ((frame.rows?.length ?? 0) > height || (frame.deltaRows?.length ?? 0) > height)
    return !1;
  let validCells = (cells) => {
    if (cells.length > width)
      return !1;
    let end = 0;
    for (let [x, text, span, style] of cells) {
      if (!Number.isInteger(x) || !Number.isInteger(span) || x < end || span < 1 || x > width - span || !fitsUTF8(text, HOST_WIRE_MAX_CELL_TEXT_BYTES) || !Number.isInteger(style) || style < 0 || style >= styleCount)
        return !1;
      end = x + span;
    }
    return !0;
  };
  if (frame.rows && !frame.rows.every(validCells))
    return !1;
  if (frame.deltaRows?.length) {
    let seen = /* @__PURE__ */ new Set;
    for (let [y, cells] of frame.deltaRows) {
      if (y < 0 || y >= height || seen.has(y) || !validCells(cells))
        return !1;
      seen.add(y);
    }
  }
  if ((frame.images?.length ?? 0) > HOST_WIRE_MAX_IMAGES)
    return !1;
  for (let image of frame.images ?? []) {
    if (!fitsUTF8(image.id, 1024))
      return !1;
    if (image.pixelSize) {
      let [w, h] = image.pixelSize;
      if (!Number.isInteger(w) || !Number.isInteger(h) || w < 0 || h < 0 || w > 8192 || h > 8192 || w * h > 16777216)
        return !1;
    }
  }
  for (let entries of [
    frame.accessibilityTree,
    frame.accessibilityAnnouncements,
    frame.scrollRegions,
    frame.linkTargets
  ])
    if ((entries?.length ?? 0) > HOST_WIRE_MAX_METADATA_ENTRIES)
      return !1;
  for (let dimension of [frame.preferredGridWidth, frame.preferredGridHeight])
    if (dimension !== void 0 && dimension > HOST_WIRE_MAX_GRID_DIMENSION)
      return !1;
  if (!fitsWireGrid(frame.preferredGridWidth ?? 0, frame.preferredGridHeight ?? 0))
    return !1;
  if ((frame.links?.length ?? 0) > height || (frame.damage?.textRows.length ?? 0) > height)
    return !1;
  for (let rows of [frame.links, frame.damage?.textRows]) {
    if (!rows?.length)
      continue;
    let seenRows = /* @__PURE__ */ new Set;
    for (let [y, ranges] of rows) {
      if (!Number.isInteger(y) || y < 0 || y >= height || seenRows.has(y) || ranges.length > width)
        return !1;
      seenRows.add(y);
      let end = 0;
      for (let range of ranges) {
        let [start, lengthOrEnd] = range, stop = range.length === 3 ? start + lengthOrEnd : lengthOrEnd;
        if (!Number.isInteger(start) || !Number.isInteger(stop) || start < 0 || range.length === 3 && start < end || stop < start || stop > width)
          return !1;
        end = stop;
      }
    }
  }
  return !0;
}

// dist/src/HostGeometryProtocol.js
function isGeometryRevision(value, allowAcknowledgement = !1) {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= (allowAcknowledgement ? 0 : 1);
}
function isHostGeometryRequest(request) {
  return isGeometryRevision(request.revision) && request.columns > 0 && request.rows > 0 && fitsWireGrid(request.columns, request.rows) && [request.cellWidth, request.cellHeight].every((value) => Number.isInteger(value) && value > 0 && value <= 8192);
}
function encodeGeometryControlMessage(request) {
  if (!isHostGeometryRequest(request))
    throw RangeError("Invalid host geometry request");
  return (/* @__PURE__ */ new TextEncoder()).encode(`\x1Egeometry:${request.revision}:${request.columns}:${request.rows}:${request.cellWidth}:${request.cellHeight}
`);
}

// dist/src/EditingWire.js
function browserEditingConvention(platform = globalThis.window?.navigator?.userAgentData?.platform ?? globalThis.window?.navigator?.platform ?? "") {
  if (/^(Mac|iPhone|iPad|iPod|iOS)/i.test(platform))
    return "apple";
  if (/^(Win|Linux|X11|Android|Chrome OS|CrOS)/i.test(platform))
    return "desktop";
  return "unknownBrowser";
}
function editingTextFits(value) {
  return typeof value === "string" && fitsUTF8(value, 1048576) && !/\p{Cs}/u.test(value);
}
var segmenter = typeof Intl.Segmenter === "function" ? new Intl.Segmenter(void 0, { granularity: "grapheme" }) : void 0;
function isEditingCharacter(value) {
  if (typeof value !== "string" || !value || !fitsUTF8(value, 256) || /[\p{Cc}\p{Cs}]/u.test(value))
    return !1;
  return segmenter ? segmenter.segment(value).containing(0)?.segment === value : Array.from(value).length === 1;
}
function hasOnly(value, allowed) {
  return value !== null && typeof value === "object" && !Array.isArray(value) && Object.keys(value).every((key) => allowed.includes(key));
}
function counter(value, positive = !1) {
  return typeof value === "string" && (!positive || value !== "0") && normalizeWireUInt64(value) === value;
}
function capture(value) {
  return hasOnly(value, EDITING_CAPTURE_FIELDS) && EDITING_KEY_TOKENS.includes(value.key) && Number.isInteger(value.modifiers) && value.modifiers >= 0 && value.modifiers <= 63 && (value.key === "character" ? isEditingCharacter(value.character) : value.character === void 0);
}
function clipboard(value, secure) {
  return hasOnly(value, EDITING_CLIPBOARD_FIELDS) && counter(value.id) && CLIPBOARD_OPERATION_TOKENS.includes(value.operation) && (value.operation === "read" ? value.text === void 0 : !secure && editingTextFits(value.text));
}
function offset(value) {
  return Number.isInteger(value) && value >= 0 && value <= 2147483647;
}
function rect(value) {
  return Array.isArray(value) && value.length === 4 && value.every(offset);
}
function isBrowserEditingFrame(value) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    return !1;
  let frame = value, secure = frame.editor === "secureField";
  if (frame.typingTransformed !== void 0 && (frame.typingTransformed !== !0 || !frame.accepted || frame.acknowledged === "0" || secure || !frame.editable || !frame.editor || frame.panelActive))
    return !1;
  if (!frame.editor && (frame.anchorBounds !== void 0 || frame.caret !== void 0 || frame.visibleRange !== void 0 || frame.selectionRects !== void 0 || frame.panelActive !== void 0))
    return !1;
  if (frame.panelActive !== void 0 && (typeof frame.panelActive !== "boolean" || secure && frame.panelActive))
    return !1;
  return counter(frame.generation, !0) && counter(frame.revision) && counter(frame.acknowledged) && typeof frame.accepted === "boolean" && typeof frame.target === "string" && frame.target.length > 0 && fitsUTF8(frame.target, 16384) && !/\p{Cs}/u.test(frame.target) && Array.isArray(frame.capture) && frame.capture.length <= 512 && frame.capture.every(capture) && (frame.editor === void 0 ? frame.editable === void 0 && frame.clipboard === void 0 : (secure || frame.editor === "textField" || frame.editor === "textEditor") && typeof frame.editable === "boolean") && (frame.clipboard === void 0 || clipboard(frame.clipboard, secure)) && (frame.anchorBounds === void 0 || !secure && rect(frame.anchorBounds)) && (frame.caret === void 0 || !secure && rect(frame.caret)) && (frame.selectionRects === void 0 || !secure && Array.isArray(frame.selectionRects) && frame.selectionRects.length <= 65536 && frame.selectionRects.every(rect)) && (frame.visibleRange === void 0 || !secure && Array.isArray(frame.visibleRange) && frame.visibleRange.length === 2 && frame.visibleRange.every(offset) && frame.visibleRange[0] <= frame.visibleRange[1]);
}
var encoder = /* @__PURE__ */ new TextEncoder;
function encodeBrowserInput(frame, sequence, input) {
  let body = JSON.stringify({
    sequence,
    target: frame.target,
    generation: frame.generation,
    ...input.name === "textEdit2" ? { revision: frame.revision } : {},
    ...input.data
  }), record = `\x1E${input.name}:${body}`;
  if (!fitsUTF8(record, 4194304))
    return;
  return encoder.encode(`${record}
`);
}

// dist/src/HostWireJSON.js
var WireJSONAdmission = class {
  objects = [];
  check(text, startIndex = 0) {
    try {
      return this.scan(text, startIndex);
    } finally {
      for (let object of this.objects)
        object.keys.length = 0, object.overflow = void 0;
    }
  }
  scan(text, startIndex) {
    if (!Number.isInteger(startIndex) || startIndex < 0 || startIndex > text.length)
      return "ambiguous";
    let depth = 0, objects = this.objects, objectCount = 0;
    for (let i = startIndex;i < text.length; i++) {
      let c = text.charCodeAt(i);
      if (c === 34) {
        let start = ++i, escaped = !1;
        for (;i < text.length; i++) {
          let next = text.charCodeAt(i);
          if (next === 92)
            escaped = !0, i++;
          else if (next === 34)
            break;
        }
        if (i >= text.length)
          return "ambiguous";
        let end = i + 1;
        while (end < text.length) {
          let space = text.charCodeAt(end);
          if (space !== 32 && space !== 9 && space !== 10 && space !== 13)
            break;
          end++;
        }
        if (text.charCodeAt(end) === 58) {
          let object = objects[objectCount - 1];
          if (!object || object.depth !== depth)
            return "ambiguous";
          let key;
          if (escaped) {
            let decoded = decodeEscapedKey(text.slice(start, i));
            if (decoded === void 0)
              return "ambiguous";
            key = objectKey(decoded, 0, decoded.length);
          } else
            key = objectKey(text, start, i);
          if (object.overflow) {
            if (object.overflow.has(key))
              return "ambiguous";
            object.overflow.add(key);
          } else {
            if (object.keys.includes(key))
              return "ambiguous";
            if (object.keys.length === 16)
              object.overflow = new Set(object.keys), object.overflow.add(key);
            else
              object.keys.push(key);
          }
        }
      } else if (c === 123 || c === 91) {
        if (++depth > HOST_WIRE_MAX_JSON_DEPTH)
          return "depth";
        if (c === 123) {
          let object = objects[objectCount];
          if (object)
            object.depth = depth;
          else
            objects.push({
              depth,
              keys: [],
              overflow: void 0
            });
          objectCount++;
        }
      } else if (c === 125 || c === 93) {
        if (depth === 0)
          return "ambiguous";
        let object = objects[objectCount - 1];
        if (c === 125) {
          if (!object || object.depth !== depth)
            return "ambiguous";
          object.keys.length = 0, object.overflow = void 0, objectCount--;
        } else if (object?.depth === depth)
          return "ambiguous";
        depth--;
      } else if (c === 45 || c >= 48 && c <= 57) {
        let start = i, exponent = !1;
        while (i < text.length) {
          let digit = text.charCodeAt(i);
          if (digit === 69 || digit === 101)
            exponent = !0;
          else if (digit !== 43 && digit !== 45 && digit !== 46 && (digit < 48 || digit > 57))
            break;
          i++;
        }
        if ((exponent || i - start > 308) && !Number.isFinite(Number(text.slice(start, i))))
          return "ambiguous";
        i--;
      }
    }
    return depth === 0 ? "admitted" : "ambiguous";
  }
};
function objectKey(text, start, end) {
  switch (end - start) {
    case 0:
      return 0;
    case 1:
      return 1 + text.charCodeAt(start);
    case 2:
      return 65537 + text.charCodeAt(start) * 65536 + text.charCodeAt(start + 1);
    default:
      return text.slice(start, end);
  }
}
function decodeEscapedKey(key) {
  let invalid = !1, decoded = key.replace(/\\(u[0-9a-fA-F]{4}|.)/g, (_, code) => {
    if (code[0] === "u")
      return String.fromCharCode(Number.parseInt(code.slice(1), 16));
    switch (code) {
      case '"':
        return '"';
      case "\\":
        return "\\";
      case "/":
        return "/";
      case "b":
        return "\b";
      case "f":
        return "\f";
      case "n":
        return `
`;
      case "r":
        return "\r";
      case "t":
        return "\t";
      default:
        return invalid = !0, "";
    }
  });
  return invalid ? void 0 : decoded;
}

// dist/src/HostWireTransport.js
var noRecoveredImagePayloads = Object.freeze([]), streamingDecodeOptions = Object.freeze({ stream: !0 });
function invalidAccessibilityField(field) {
  throw TypeError(`invalid accessibility ${field}`);
}
function escapedAccessibilityField(value, field, nonempty = !1) {
  if (typeof value !== "string" || nonempty && !value.length)
    return invalidAccessibilityField(field);
  try {
    return encodeURIComponent(value);
  } catch {
    return invalidAccessibilityField(field);
  }
}
function encodeAccessibilityActionMessage(target, request, requestID) {
  let encodedTarget = escapedAccessibilityField(target, "target", !0), id = requestID === void 0 ? void 0 : normalizeWireUInt64(requestID);
  if (requestID !== void 0 && id === void 0)
    invalidAccessibilityField("requestID");
  if (!request || typeof request !== "object")
    invalidAccessibilityField("request");
  let action = request.action, value = "";
  switch (action) {
    case "focus":
    case "accessibilityFocus":
    case "accessibilityBlur":
    case "activate":
    case "increment":
    case "decrement":
      break;
    case "custom":
      value = `:name:${escapedAccessibilityField(request.name, "name", !0)}`;
      break;
    case "editText":
    case "selectText": {
      let { text: sourceText, anchor, head } = request, text = escapedAccessibilityField(sourceText, "text");
      for (let offset2 of [anchor, head])
        if (!Number.isSafeInteger(offset2) || offset2 < 0 || offset2 > sourceText.length)
          invalidAccessibilityField("UTF-16 selection");
      value = `:text:${text}:${anchor}:${head}`;
      break;
    }
    case "setValue": {
      let payload = request.value;
      if (!payload || typeof payload !== "object")
        invalidAccessibilityField("value");
      let payloadValue = payload.value;
      switch (payload.type) {
        case "text":
          value = `:text:${escapedAccessibilityField(payloadValue, "value")}`;
          break;
        case "boolean":
          if (typeof payloadValue !== "boolean")
            invalidAccessibilityField("boolean value");
          value = `:boolean:${payloadValue}`;
          break;
        case "number":
          if (typeof payloadValue !== "number" || !Number.isFinite(payloadValue))
            invalidAccessibilityField("number value");
          value = `:number:${payloadValue}`;
          break;
        default:
          invalidAccessibilityField("value type");
      }
      break;
    }
    default:
      invalidAccessibilityField("action");
  }
  let command = `\x1Eaccessibility:${id === void 0 ? "" : `${id}:`}${encodedTarget}:${action}${value}
`;
  if (command.length > HOST_WIRE_MAX_RECORD_BYTES)
    invalidAccessibilityField("record size");
  return textEncoder.encode(command);
}
var recordPrefix = "\x1E", textEncoder = /* @__PURE__ */ new TextEncoder;
function isWebHostImageRecoveryId(id) {
  return id.length > 0 && id.length <= 1024 && fitsUTF8(id, 1024);
}
var WebHostOutputDecoder = class {
  jsonAdmission = new WireJSONAdmission;
  textDecoder = new TextDecoder("utf-8", { fatal: !0 });
  bufferedText = "";
  bufferedBytes = 0;
  discardingLine = !1;
  lastSurfaceFrame;
  lastEpoch;
  lastGen;
  lastPresentedEpoch;
  keyframeResyncOutstanding = !1;
  keyframeResyncPending = !1;
  imageResyncOutstandingIds = /* @__PURE__ */ new Set;
  imageResyncPendingIds = /* @__PURE__ */ new Set;
  feed(chunk) {
    let records = [], offset2 = 0;
    while (offset2 < chunk.length) {
      let newline = chunk.indexOf(10, offset2), end = newline < 0 ? chunk.length : newline;
      if (!this.discardingLine)
        if (end - offset2 > HOST_WIRE_MAX_RECORD_BYTES - this.bufferedBytes)
          this.bufferedText = "", this.bufferedBytes = 0, this.textDecoder = new TextDecoder("utf-8", { fatal: !0 }), this.discardingLine = !0, records.push(this.refuseBudget());
        else {
          this.bufferedBytes += end - offset2;
          try {
            this.bufferedText += this.textDecoder.decode(chunk.subarray(offset2, end), newline < 0 ? streamingDecodeOptions : void 0);
          } catch {
            records.push(this.refuseUTF8());
          }
        }
      if (newline >= 0) {
        if (!this.discardingLine)
          try {
            records.push(this.decodeLine(this.bufferedText));
          } catch {
            records.push(this.refuseUTF8());
          }
        this.bufferedText = "", this.bufferedBytes = 0, this.discardingLine = !1;
      }
      offset2 = end + 1;
    }
    if (this.bufferedText.length > 4096 && !this.bufferedText.startsWith(recordPrefix))
      records.push({
        type: "text",
        text: this.bufferedText
      }), this.bufferedText = "", this.bufferedBytes = 0;
    return records;
  }
  flush() {
    try {
      this.bufferedText += this.textDecoder.decode();
    } catch {
      let refused = this.refuseUTF8();
      return this.discardingLine = !1, [refused];
    }
    if (this.bufferedBytes = 0, this.discardingLine = !1, !this.bufferedText)
      return [];
    let text = this.bufferedText;
    return this.bufferedText = "", [this.decodeLine(text)];
  }
  rejectOversizedMessage() {
    return this.bufferedText = "", this.bufferedBytes = 0, this.discardingLine = !1, this.textDecoder = new TextDecoder("utf-8", { fatal: !0 }), this.refuseBudget();
  }
  takeResyncRequest(maximumEncodedBytes) {
    if (this.keyframeResyncPending)
      return this.keyframeResyncPending = !1, { scope: "keyframe" };
    if (this.imageResyncPendingIds.size === 0)
      return;
    let { ids, rejectedIds } = boundedImageResyncIds([...this.imageResyncPendingIds].sort(), maximumEncodedBytes);
    for (let id of rejectedIds)
      this.imageResyncPendingIds.delete(id), this.imageResyncOutstandingIds.delete(id);
    for (let id of ids)
      this.imageResyncPendingIds.delete(id);
    if (ids.length === 0)
      return;
    return {
      scope: "images",
      ids
    };
  }
  requestImagePayloads(ids) {
    let firstAccepted = [], acceptedIds;
    for (let id of ids) {
      if (!isWebHostImageRecoveryId(id))
        continue;
      if (!this.imageResyncOutstandingIds.has(id)) {
        if (this.imageResyncOutstandingIds.size >= 1024)
          continue;
        this.imageResyncOutstandingIds.add(id), this.imageResyncPendingIds.add(id);
      }
      if (acceptedIds)
        acceptedIds.add(id);
      else if (firstAccepted.length === 0)
        firstAccepted.push(id);
      else if (firstAccepted[0] !== id)
        acceptedIds = /* @__PURE__ */ new Set([firstAccepted[0], id]);
    }
    return acceptedIds ? [...acceptedIds] : firstAccepted;
  }
  prepareToPresentSurface(frame) {
    if (this.imageResyncOutstandingIds.size === 0) {
      if (frame.epoch !== void 0)
        this.lastPresentedEpoch = frame.epoch;
      return noRecoveredImagePayloads;
    }
    return this.preparePendingImageRepairs(frame);
  }
  preparePendingImageRepairs(frame) {
    let recoveredImagePayloadIds = [];
    if (this.imageResyncOutstandingIds.size > 0) {
      for (let image of frame.images ?? [])
        if (image.dataBase64 !== void 0 && this.imageResyncOutstandingIds.delete(image.id))
          recoveredImagePayloadIds.push(image.id), this.imageResyncPendingIds.delete(image.id);
    }
    if (this.resetImageResyncForEpoch(frame.epoch), this.imageResyncOutstandingIds.size > 0) {
      let presentedIds = /* @__PURE__ */ new Set;
      for (let image of frame.images ?? [])
        if (this.imageResyncOutstandingIds.has(image.id))
          presentedIds.add(image.id);
      for (let id of this.imageResyncOutstandingIds)
        if (!presentedIds.has(id))
          this.imageResyncOutstandingIds.delete(id), this.imageResyncPendingIds.delete(id);
    }
    if (frame.epoch !== void 0)
      this.lastPresentedEpoch = frame.epoch;
    return recoveredImagePayloadIds.sort();
  }
  resyncRequestDeliveryFailed(request) {
    if (request.scope === "keyframe") {
      if (this.keyframeResyncOutstanding)
        this.keyframeResyncPending = !0;
      return;
    }
    for (let id of request.ids ?? [])
      if (this.imageResyncOutstandingIds.has(id))
        this.imageResyncPendingIds.add(id);
  }
  decodeLine(line) {
    if (line.startsWith(recordPrefix)) {
      let admission = this.jsonAdmission.check(line, line.indexOf(":") + 1);
      if (admission === "depth")
        return this.refuseBudget();
      if (admission !== "admitted") {
        if (line.startsWith(`${recordPrefix}surface:`))
          return this.refuseInvalidRecord(line);
        return {
          type: "text",
          text: `${line}
`
        };
      }
    }
    if (line.startsWith(`${recordPrefix}clipboard:`)) {
      try {
        let record = JSON.parse(line.slice(`${recordPrefix}clipboard:`.length));
        if (isHostWireClipboardRecord(record))
          return {
            type: "clipboard",
            text: record.text
          };
      } catch {}
      return {
        type: "text",
        text: `${line}
`
      };
    }
    if (line.startsWith(`${recordPrefix}runtimeIssue:`)) {
      try {
        let record = JSON.parse(line.slice(`${recordPrefix}runtimeIssue:`.length));
        if (isHostWireRuntimeIssue(record))
          return {
            type: "runtimeIssue",
            issue: record
          };
      } catch {}
      return {
        type: "text",
        text: `${line}
`
      };
    }
    if (line.startsWith(`${recordPrefix}frameDiagnostic:`)) {
      try {
        let record = JSON.parse(line.slice(`${recordPrefix}frameDiagnostic:`.length));
        if (isHostWireFrameDiagnosticRecord(record))
          return {
            type: "frameDiagnostic",
            diagnostic: record
          };
      } catch {}
      return {
        type: "text",
        text: `${line}
`
      };
    }
    if (!line.startsWith(`${recordPrefix}surface:`))
      return {
        type: "text",
        text: `${line}
`
      };
    try {
      let frame = JSON.parse(line.slice(`${recordPrefix}surface:`.length));
      if (declaresUnsupportedHostWireVersion(frame))
        return {
          type: "runtimeIssue",
          raisedByPage: !0,
          issue: {
            severity: "error",
            origin: "host",
            code: "surface.unsupportedVersion",
            message: `SwiftTUI surface version ${frame.version} is not the supported 4`,
            description: `The app emitted a surface record with version ${frame.version}, but this @swifttui/web runtime understands version 4 only. Use a SwiftTUI release and an @swifttui/web release that share a version.`
          }
        };
      let paths = expandRelativeAccessibilityPaths(frame?.accessibilityTree);
      if (paths === "budgetExceeded")
        return this.refuseBudget();
      if (paths === "invalid")
        return this.refuseInvalidRecord(line);
      if (frame && typeof frame === "object" && "accessibilityActionResponse" in frame)
        if (!isAccessibilityActionResponse(frame.accessibilityActionResponse))
          delete frame.accessibilityActionResponse;
        else
          frame.accessibilityActionResponse.requestID = normalizeWireUInt64(frame.accessibilityActionResponse.requestID);
      if (isHostWireFrame(frame)) {
        if (!fitsHostWireBudget(frame))
          return this.refuseBudget();
        return this.lastSurfaceFrame = frame, this.lastEpoch = frame.epoch, this.lastGen = frame.gen, this.keyframeResyncOutstanding = !1, this.keyframeResyncPending = !1, {
          type: "surface",
          frame
        };
      }
      if (isHostWireDeltaFrame(frame)) {
        if (!fitsHostWireBudget(frame))
          return this.refuseBudget();
        let carriesDeliveryStamps = frame.epoch !== void 0 || frame.gen !== void 0 || frame.baselineGen !== void 0;
        if (!this.lastSurfaceFrame || this.lastSurfaceFrame.width !== frame.width || this.lastSurfaceFrame.height !== frame.height) {
          if (carriesDeliveryStamps)
            this.requestKeyframeResync();
          return {
            type: "surfaceDropped",
            reason: "noBaseline"
          };
        }
        if (this.keyframeResyncOutstanding || carriesDeliveryStamps && (frame.epoch === void 0 || frame.gen === void 0 || frame.baselineGen === void 0 || frame.epoch !== this.lastEpoch || frame.baselineGen !== this.lastGen))
          return this.requestKeyframeResync(), {
            type: "surfaceDropped",
            reason: "staleBaseline"
          };
        let materialized = this.materializeDeltaFrame(frame);
        if (materialized)
          return this.lastSurfaceFrame = materialized, this.lastEpoch = frame.epoch, this.lastGen = frame.gen, {
            type: "surface",
            frame: materialized
          };
        this.requestKeyframeResync();
      }
    } catch {}
    return this.refuseInvalidRecord(line);
  }
  refuseInvalidRecord(line) {
    return this.requestKeyframeResync(), {
      type: "text",
      text: `${line}
`
    };
  }
  requestKeyframeResync() {
    if (this.keyframeResyncOutstanding)
      return;
    this.keyframeResyncOutstanding = !0, this.keyframeResyncPending = !0;
  }
  refuseUTF8() {
    return this.bufferedText = "", this.bufferedBytes = 0, this.discardingLine = !0, this.textDecoder = new TextDecoder("utf-8", { fatal: !0 }), this.requestKeyframeResync(), {
      type: "text",
      text: `host.wire.invalidUTF8: record discarded
`
    };
  }
  refuseBudget() {
    return this.requestKeyframeResync(), {
      type: "surfaceDropped",
      reason: "budgetExceeded"
    };
  }
  resetImageResyncForEpoch(epoch) {
    if (epoch === void 0 || epoch === this.lastPresentedEpoch)
      return;
    this.imageResyncOutstandingIds.clear(), this.imageResyncPendingIds.clear();
  }
  materializeDeltaFrame(frame) {
    let baseline = this.lastSurfaceFrame;
    if (!baseline)
      return;
    let styles = this.materializeDeltaStyles(frame, baseline);
    if (!styles)
      return;
    let rows = baseline.rows.slice();
    for (let [row, cells] of frame.deltaRows) {
      if (!Number.isSafeInteger(row) || row < 0 || row >= frame.height)
        return;
      rows[row] = cells;
    }
    return {
      version: baseline.version,
      epoch: frame.epoch,
      gen: frame.gen,
      sequence: frame.sequence,
      geometryRevision: frame.geometryRevision,
      viewportRevision: frame.viewportRevision,
      width: frame.width,
      height: frame.height,
      styles,
      rows,
      images: frame.images,
      damage: frame.damage,
      editingInputV2: frame.editingInputV2,
      accessibilityTree: frame.accessibilityTree,
      accessibilityActionResponse: frame.accessibilityActionResponse,
      accessibilityFocusRequest: frame.accessibilityFocusRequest,
      accessibilityAnnouncements: frame.accessibilityAnnouncements,
      scrollRegions: frame.scrollRegions,
      dragRegions: frame.dragRegions,
      links: frame.links,
      linkTargets: frame.linkTargets,
      focusIndicator: frame.focusIndicator,
      preferredGridWidth: frame.preferredGridWidth,
      preferredGridHeight: frame.preferredGridHeight
    };
  }
  materializeDeltaStyles(frame, baseline) {
    if (frame.stylesBase === void 0)
      return frame.styles;
    if (frame.stylesBase !== baseline.styles.length)
      return;
    return baseline.styles.concat(frame.styles);
  }
};
function boundedImageResyncIds(sortedIds, maximumEncodedBytes) {
  if (maximumEncodedBytes === void 0 || !Number.isFinite(maximumEncodedBytes))
    return {
      ids: sortedIds,
      rejectedIds: []
    };
  let emptyRequestBytes = encodeResyncControlMessage({
    scope: "images",
    ids: []
  }).byteLength, normalizedMaximum = Math.max(0, Math.floor(maximumEncodedBytes)), ids = [], rejectedIds = [], encodedBytes = emptyRequestBytes;
  for (let id of sortedIds) {
    let separatorBytes = ids.length === 0 ? 0 : 1, idBytes = textEncoder.encode(JSON.stringify(id)).byteLength;
    if (encodedBytes + separatorBytes + idBytes > normalizedMaximum) {
      if (ids.length === 0) {
        rejectedIds.push(id);
        continue;
      }
      break;
    }
    if (ids.push(id), encodedBytes += separatorBytes + idBytes, encodedBytes >= normalizedMaximum)
      break;
  }
  return {
    ids,
    rejectedIds
  };
}
function declaresUnsupportedHostWireVersion(value) {
  if (!value || typeof value !== "object")
    return !1;
  let version = value.version;
  return typeof version === "number" && Number.isSafeInteger(version) && version !== 4;
}
function isHostWireClipboardRecord(value) {
  return !!value && typeof value === "object" && typeof value.text === "string";
}
function isHostWireRuntimeIssue(value) {
  if (!value || typeof value !== "object")
    return !1;
  let record = value;
  return (record.severity === "warning" || record.severity === "error") && typeof record.code === "string" && typeof record.message === "string" && typeof record.description === "string" && (record.origin === void 0 || typeof record.origin === "string") && (record.identity === void 0 || typeof record.identity === "string") && (record.viewType === void 0 || typeof record.viewType === "string");
}
function isHostWireFrameDiagnosticRecord(value) {
  if (!value || typeof value !== "object")
    return !1;
  let record = value;
  return record.format === "swift-tui-frame-diagnostics-v1" && Array.isArray(record.header) && record.header.every((field) => typeof field === "string") && Array.isArray(record.fields) && record.fields.every((field) => typeof field === "string");
}
function encodeResizeControlMessage(columns, rows, cellWidth, cellHeight) {
  let normalizedColumns = Math.max(1, Math.round(columns)), normalizedRows = Math.max(1, Math.round(rows));
  if (cellWidth && cellHeight)
    return textEncoder.encode(`${recordPrefix}resize:${normalizedColumns}:${normalizedRows}:${Math.max(1, Math.round(cellWidth))}:${Math.max(1, Math.round(cellHeight))}
`);
  return textEncoder.encode(`${recordPrefix}resize:${normalizedColumns}:${normalizedRows}
`);
}
function encodeRenderStyleControlMessage(style) {
  let encoded = encodeWebHostTerminalRenderStyleBase64(style);
  return textEncoder.encode(`${recordPrefix}style:${encoded}
`);
}
function encodeCapabilitiesControlMessage() {
  return textEncoder.encode(`${recordPrefix}caps:{"acceptsDeltaFrames":true,"styleAppend":true,"geometryRevisions":true,"sharedViewport":true,"relativeAccessibilityPaths":true,"editingInputV2":true,"editingConvention":"${browserEditingConvention()}"}
`);
}
function encodePointerCapabilitiesControlMessage(supportsScrollPanning) {
  return textEncoder.encode(`${recordPrefix}pointer:panning=${supportsScrollPanning ? 1 : 0}
`);
}
function encodeResyncControlMessage(request) {
  let payload = request.scope === "keyframe" ? { scope: "keyframe" } : {
    scope: "images",
    ...request.ids === void 0 ? {} : { ids: request.ids }
  };
  return textEncoder.encode(`${recordPrefix}resync:${JSON.stringify(payload)}
`);
}
function encodeKeyInputMessage(input) {
  let modifiers = input.modifiers ?? 0;
  if (!Number.isInteger(modifiers) || modifiers < 0 || modifiers > 7)
    throw RangeError("Legacy key modifiers must fit in three bits");
  if (input.key === "character")
    return textEncoder.encode(`${recordPrefix}key:character:${encodeURIComponent(input.character ?? "")}:${modifiers}
`);
  return textEncoder.encode(`${recordPrefix}key:${input.key}:${modifiers}
`);
}
function encodePasteInputMessage(text) {
  return textEncoder.encode(`${recordPrefix}paste:${encodeURIComponent(text)}
`);
}
function encodeMouseInputMessage(input, geometryRevision, viewportRevision) {
  if (viewportRevision !== void 0 && (!isGeometryRevision(viewportRevision) || geometryRevision === void 0 || !isGeometryRevision(geometryRevision, !0)))
    throw RangeError("Invalid shared viewport pointer revision");
  if (viewportRevision === void 0 && geometryRevision !== void 0 && !isGeometryRevision(geometryRevision))
    throw RangeError("Invalid pointer geometry revision");
  let { pointer, modifiers = 0 } = input;
  if (!Number.isInteger(modifiers) || modifiers < 0 || modifiers > (pointer ? 63 : 7))
    throw RangeError("Invalid mouse modifiers");
  if (pointer && (!Number.isInteger(pointer.id) || pointer.id < 0 || pointer.id > 2147483647 || !Number.isInteger(pointer.count) || pointer.count < 0 || pointer.count > 255))
    throw RangeError("Invalid pointer identity or click count");
  return textEncoder.encode(recordPrefix + [
    ...pointer ? [
      "mouse2",
      geometryRevision ?? 0,
      viewportRevision ?? 0,
      pointer.id,
      pointer.count,
      pointer.touch ? 1 : 0
    ] : viewportRevision !== void 0 ? [
      "mouseViewport",
      geometryRevision,
      viewportRevision
    ] : geometryRevision === void 0 ? ["mouse"] : ["mouseGeometry", geometryRevision],
    input.kind,
    formatCellCoordinate(input.x),
    formatCellCoordinate(input.y),
    input.button ?? "none",
    Math.round(input.deltaX ?? 0),
    Math.round(input.deltaY ?? 0),
    modifiers
  ].join(":") + `
`);
}
function formatCellCoordinate(value) {
  return Number.isFinite(value) ? String(value) : "0";
}
function isHostWireFrame(value) {
  if (!value || typeof value !== "object")
    return !1;
  let frame = value;
  return frame.version === 4 && frame.encoding === void 0 && frame.epoch === void 0 === (frame.gen === void 0) && (frame.sequence === void 0 || Number.isSafeInteger(frame.sequence) && frame.sequence >= 0) && isSurfaceGridDimension(frame.width) && isSurfaceGridDimension(frame.height) && Array.isArray(frame.styles) && Array.isArray(frame.rows) && frame.rows.every(isHostWireRow) && (frame.images === void 0 || isHostWireImages(frame.images)) && (frame.damage === void 0 || isHostWireDamage(frame.damage)) && (frame.accessibilityActionResponse === void 0 || isAccessibilityActionResponse(frame.accessibilityActionResponse)) && (frame.accessibilityTree === void 0 || isHostWireAccessibilityNodes(frame.accessibilityTree)) && (frame.accessibilityAnnouncements === void 0 || isHostWireAccessibilityAnnouncements(frame.accessibilityAnnouncements)) && (frame.scrollRegions === void 0 || isHostWireScrollRegions(frame.scrollRegions)) && hasValidAdditiveFrameFields(frame);
}
function isHostWireDeltaFrame(value) {
  if (!value || typeof value !== "object")
    return !1;
  let frame = value;
  return frame.version === 4 && frame.encoding === "delta" && (frame.sequence === void 0 || Number.isSafeInteger(frame.sequence) && frame.sequence >= 0) && isSurfaceGridDimension(frame.width) && isSurfaceGridDimension(frame.height) && Array.isArray(frame.styles) && Array.isArray(frame.deltaRows) && frame.deltaRows.every(isHostWireDeltaRow) && isOptionalSafeInteger(frame.baselineGen) && isOptionalSafeInteger(frame.stylesBase) && (frame.images === void 0 || isHostWireImages(frame.images)) && (frame.damage === void 0 || isHostWireDamage(frame.damage)) && (frame.accessibilityActionResponse === void 0 || isAccessibilityActionResponse(frame.accessibilityActionResponse)) && (frame.accessibilityTree === void 0 || isHostWireAccessibilityNodes(frame.accessibilityTree)) && (frame.accessibilityAnnouncements === void 0 || isHostWireAccessibilityAnnouncements(frame.accessibilityAnnouncements)) && (frame.scrollRegions === void 0 || isHostWireScrollRegions(frame.scrollRegions)) && hasValidAdditiveFrameFields(frame);
}
function isSurfaceGridDimension(value) {
  return typeof value === "number" && Number.isInteger(value) && value >= 0 && value <= 2147483647;
}
function hasValidAdditiveFrameFields(frame) {
  return (frame.editingInputV2 === void 0 || isBrowserEditingFrame(frame.editingInputV2)) && (frame.accessibilityFocusRequest === void 0 || isAccessibilityFocusRequest(frame.accessibilityFocusRequest)) && isOptionalSafeInteger(frame.epoch) && isOptionalSafeInteger(frame.gen) && (frame.geometryRevision === void 0 || isGeometryRevision(frame.geometryRevision, !0)) && (frame.viewportRevision === void 0 || isGeometryRevision(frame.viewportRevision) && frame.geometryRevision !== void 0) && (frame.dragRegions === void 0 || Array.isArray(frame.dragRegions) && frame.dragRegions.length <= HOST_WIRE_MAX_METADATA_ENTRIES && frame.dragRegions.every((rect2) => isHostWireRect(rect2) && rect2.every(Number.isSafeInteger) && rect2[0] >= 0 && rect2[1] >= 0 && rect2[2] > 0 && rect2[3] > 0 && rect2[0] + rect2[2] <= (frame.width ?? 0) && rect2[1] + rect2[3] <= (frame.height ?? 0))) && (frame.links === void 0 || isHostWireLinks(frame.links)) && (frame.linkTargets === void 0 || isHostWireLinkTargets(frame.linkTargets)) && (frame.focusIndicator === void 0 || isHostWireFocusIndicator(frame.focusIndicator)) && (frame.preferredGridWidth === void 0 || Number.isSafeInteger(frame.preferredGridWidth) && frame.preferredGridWidth >= 0) && (frame.preferredGridHeight === void 0 || Number.isSafeInteger(frame.preferredGridHeight) && frame.preferredGridHeight >= 0);
}
function isAccessibilityFocusRequest(value) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    return !1;
  let request = value;
  return typeof request.generation === "string" && normalizeWireUInt64(request.generation) === request.generation && (request.target === void 0 || typeof request.target === "string");
}
function isOptionalSafeInteger(value) {
  return value === void 0 || Number.isSafeInteger(value);
}
function isHostWireLinks(value) {
  return Array.isArray(value) && value.every(isHostWireLinkRow);
}
function isHostWireLinkRow(value) {
  return Array.isArray(value) && value.length === 2 && Number.isSafeInteger(value[0]) && value[0] >= 0 && Array.isArray(value[1]) && value[1].every(isHostWireLinkRun);
}
function isHostWireLinkRun(value) {
  if (!Array.isArray(value) || value.length !== 3)
    return !1;
  let [x, span, targetIndex] = value;
  return Number.isSafeInteger(x) && x >= 0 && Number.isSafeInteger(span) && span >= 1 && Number.isSafeInteger(targetIndex) && targetIndex >= 0;
}
function isHostWireLinkTargets(value) {
  return Array.isArray(value) && value.every((entry) => typeof entry === "string");
}
function isHostWireFocusIndicator(value) {
  if (!value || typeof value !== "object")
    return !1;
  let indicator = value;
  return (indicator.focusedIdentity === void 0 || typeof indicator.focusedIdentity === "string") && typeof indicator.semantics === "string" && typeof indicator.prefersTextInput === "boolean" && typeof indicator.hasFocusedRegion === "boolean";
}
function isHostWireDeltaRow(value) {
  return Array.isArray(value) && value.length === 2 && Number.isSafeInteger(value[0]) && value[0] >= 0 && isHostWireRow(value[1]);
}
function isHostWireRow(value) {
  return Array.isArray(value) && value.every(isHostWireCell);
}
function isHostWireCell(value) {
  return Array.isArray(value) && value.length === 4 && Number.isSafeInteger(value[0]) && value[0] >= 0 && typeof value[1] === "string" && Number.isSafeInteger(value[2]) && value[2] >= 1 && Number.isSafeInteger(value[3]) && value[3] >= 0;
}
function expandRelativeAccessibilityPaths(tree) {
  if (!Array.isArray(tree) || !tree.some((node) => Array.isArray(node?.id)))
    return "admitted";
  if (tree.length > HOST_WIRE_MAX_METADATA_ENTRIES)
    return "budgetExceeded";
  let idBytes = [], remaining = HOST_WIRE_MAX_RECORD_BYTES;
  for (let node of tree) {
    let id = node?.id, length;
    if (typeof id === "string") {
      if (node.parentId !== void 0) {
        if (typeof node.parentId !== "string")
          return "invalid";
        remaining -= utf8ByteLength(node.parentId, remaining);
      }
      length = utf8ByteLength(id, remaining);
    } else {
      if (!Array.isArray(id) || id.length !== 2 || node.parentId !== void 0)
        return "invalid";
      let [parentIndex, suffix] = id;
      if (!Number.isSafeInteger(parentIndex) || parentIndex < 0 || parentIndex >= idBytes.length || typeof suffix !== "string" || !suffix.startsWith("/"))
        return "invalid";
      let parentBytes = idBytes[parentIndex];
      remaining -= parentBytes, length = parentBytes + utf8ByteLength(suffix, remaining);
    }
    if (remaining -= length, remaining < 0)
      return "budgetExceeded";
    idBytes.push(length);
  }
  for (let node of tree) {
    if (!Array.isArray(node.id))
      continue;
    let [parentIndex, suffix] = node.id;
    node.parentId = tree[parentIndex].id, node.id = node.parentId + suffix;
  }
  return "admitted";
}
function isHostWireAccessibilityNodes(value) {
  return Array.isArray(value) && value.every(isHostWireAccessibilityNode);
}
function isHostWireAccessibilityNode(value) {
  if (!value || typeof value !== "object")
    return !1;
  let node = value;
  return (node.opensLink === void 0 || typeof node.opensLink === "boolean") && (node.customActions === void 0 || Array.isArray(node.customActions) && node.customActions.length <= 65536 && node.customActions.every((name) => typeof name === "string" && name.trim().length > 0) && new Set(node.customActions).size === node.customActions.length) && (node.selection === void 0 || isAccessibilitySelection(node.selection)) && (node.textSelection === void 0 || Array.isArray(node.textSelection) && node.textSelection.length === 2 && node.textSelection.every((offset2) => Number.isSafeInteger(offset2) && offset2 >= 0)) && (node.properties === void 0 || isAccessibilityProperties(node.properties)) && typeof node.id === "string" && (node.parentId === void 0 || typeof node.parentId === "string") && isHostWireRect(node.rect) && typeof node.role === "string" && (node.label === void 0 || typeof node.label === "string") && (node.hint === void 0 || typeof node.hint === "string") && (node.hidden === void 0 || typeof node.hidden === "boolean") && (node.liveRegion === void 0 || typeof node.liveRegion === "string") && (node.cursorAnchor === void 0 || isHostWireAccessibilityPoint(node.cursorAnchor)) && (node.isFocused === void 0 || typeof node.isFocused === "boolean") && (node.isAccessibilityFocused === void 0 || typeof node.isAccessibilityFocused === "boolean") && (node.navigationCategories === void 0 || Array.isArray(node.navigationCategories) && node.navigationCategories.length <= 65536 && node.navigationCategories.every((name) => typeof name === "string" && name.trim().length > 0) && new Set(node.navigationCategories).size === node.navigationCategories.length) && (node.actionTarget === void 0 || typeof node.actionTarget === "string") && (node.actions === void 0 || Array.isArray(node.actions) && node.actions.every((action) => typeof action === "string")) && (node.isEnabled === void 0 || typeof node.isEnabled === "boolean") && (node.value === void 0 || isAccessibilityValue(node.value)) && isOptionalFiniteNumber(node.valueMin) && isOptionalFiniteNumber(node.valueMax) && isOptionalFiniteNumber(node.valueStep);
}
function isOptionalFiniteNumber(value) {
  return value === void 0 || typeof value === "number" && Number.isFinite(value);
}
function isAccessibilitySelection(value) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    return !1;
  let selection = value;
  if (![
    "menu",
    "list",
    "radioGroup",
    "segmented"
  ].includes(selection.pattern) || !Array.isArray(selection.options) || selection.options.length > 65536)
    return !1;
  let ids = /* @__PURE__ */ new Set;
  return selection.options.every((option) => {
    if (!option || typeof option !== "object" || typeof option.id !== "string" || option.id === "" || ids.has(option.id) || typeof option.label !== "string" || typeof option.isEnabled !== "boolean" || option.rect !== void 0 && (!isHostWireRect(option.rect) || !option.rect.every(Number.isFinite) || option.rect[2] <= 0 || option.rect[3] <= 0))
      return !1;
    return ids.add(option.id), !0;
  });
}
function isAccessibilityProperties(value) {
  if (!value || typeof value !== "object" || Array.isArray(value))
    return !1;
  let properties = value;
  return (properties.selected === void 0 || typeof properties.selected === "boolean") && (properties.expanded === void 0 || typeof properties.expanded === "boolean") && (properties.popup === void 0 || [
    "menu",
    "listbox",
    "tree",
    "grid",
    "dialog"
  ].includes(properties.popup)) && (properties.modal === void 0 || typeof properties.modal === "boolean") && (properties.required === void 0 || typeof properties.required === "boolean") && (properties.invalid === void 0 || typeof properties.invalid === "boolean") && (properties.busy === void 0 || typeof properties.busy === "boolean") && (properties.readOnly === void 0 || typeof properties.readOnly === "boolean") && (properties.description === void 0 || typeof properties.description === "string") && (properties.valueDescription === void 0 || typeof properties.valueDescription === "string") && (properties.language === void 0 || typeof properties.language === "string") && (properties.headingLevel === void 0 || Number.isSafeInteger(properties.headingLevel) && properties.headingLevel > 0) && (properties.level === void 0 || Number.isSafeInteger(properties.level) && properties.level > 0) && (properties.positionInSet === void 0 || Number.isSafeInteger(properties.positionInSet) && properties.positionInSet > 0) && (properties.setSize === void 0 || Number.isSafeInteger(properties.setSize) && (properties.setSize === -1 || properties.setSize >= 0)) && (properties.rowIndex === void 0 || Number.isSafeInteger(properties.rowIndex) && properties.rowIndex > 0) && (properties.columnIndex === void 0 || Number.isSafeInteger(properties.columnIndex) && properties.columnIndex > 0) && (properties.rowCount === void 0 || Number.isSafeInteger(properties.rowCount) && (properties.rowCount === -1 || properties.rowCount >= 0)) && (properties.columnCount === void 0 || Number.isSafeInteger(properties.columnCount) && (properties.columnCount === -1 || properties.columnCount >= 0)) && (properties.rowSpan === void 0 || Number.isSafeInteger(properties.rowSpan) && properties.rowSpan > 0) && (properties.columnSpan === void 0 || Number.isSafeInteger(properties.columnSpan) && properties.columnSpan > 0) && (properties.textKind === void 0 || [
    "plain",
    "paragraph",
    "code",
    "quotation"
  ].includes(properties.textKind)) && (properties.sort === void 0 || [
    "none",
    "ascending",
    "descending",
    "other"
  ].includes(properties.sort)) && (properties.labelledBy === void 0 || Array.isArray(properties.labelledBy) && properties.labelledBy.every((id) => typeof id === "string")) && (properties.describedBy === void 0 || Array.isArray(properties.describedBy) && properties.describedBy.every((id) => typeof id === "string")) && (properties.errorMessage === void 0 || Array.isArray(properties.errorMessage) && properties.errorMessage.every((id) => typeof id === "string")) && (properties.controls === void 0 || Array.isArray(properties.controls) && properties.controls.every((id) => typeof id === "string")) && (properties.owns === void 0 || Array.isArray(properties.owns) && properties.owns.every((id) => typeof id === "string")) && (properties.flowTo === void 0 || Array.isArray(properties.flowTo) && properties.flowTo.every((id) => typeof id === "string")) && (properties.activeDescendant === void 0 || typeof properties.activeDescendant === "string");
}
function isAccessibilityActionResponse(value) {
  if (!value || typeof value !== "object")
    return !1;
  let response = value;
  return typeof response.requestID === "string" && normalizeWireUInt64(response.requestID) !== void 0 && typeof response.target === "string" && response.target.length > 0 && typeof response.result === "string" && RESULT_TOKENS.includes(response.result);
}
function isAccessibilityValue(value) {
  if (!value || typeof value !== "object")
    return !1;
  let candidate = value;
  switch (candidate.type) {
    case "text":
      return typeof candidate.value === "string";
    case "boolean":
      return typeof candidate.value === "boolean";
    case "number":
      return typeof candidate.value === "number" && Number.isFinite(candidate.value);
    default:
      return !1;
  }
}
function isHostWireAccessibilityPoint(value) {
  return Array.isArray(value) && value.length === 2 && value.every((entry) => typeof entry === "number");
}
function isHostWireAccessibilityAnnouncements(value) {
  return Array.isArray(value) && value.every(isHostWireAccessibilityAnnouncement);
}
function isHostWireAccessibilityAnnouncement(value) {
  if (!value || typeof value !== "object")
    return !1;
  let announcement = value;
  return typeof announcement.message === "string" && typeof announcement.politeness === "string";
}
function isHostWireImages(value) {
  return Array.isArray(value) && value.every(isHostWireImage);
}
function isHostWireImage(value) {
  if (!value || typeof value !== "object")
    return !1;
  let image = value;
  return typeof image.id === "string" && isHostWireImageFormat(image.format) && isHostWireRect(image.bounds) && isHostWireRect(image.visibleBounds) && isHostWireScalingMode(image.scalingMode) && (image.opacity === void 0 || typeof image.opacity === "number" && Number.isFinite(image.opacity)) && (image.pixelSize === void 0 || isHostWireSize(image.pixelSize)) && (image.dataBase64 === void 0 || typeof image.dataBase64 === "string");
}
function isHostWireDamage(value) {
  if (!value || typeof value !== "object")
    return !1;
  let damage = value;
  return Array.isArray(damage.textRows) && damage.textRows.every(isHostWireDamageTextRow) && typeof damage.requiresFullTextRepaint === "boolean" && typeof damage.requiresFullGraphicsReplay === "boolean";
}
function isHostWireDamageTextRow(value) {
  return Array.isArray(value) && value.length === 2 && typeof value[0] === "number" && Array.isArray(value[1]) && value[1].every(isHostWireDamageRange);
}
function isHostWireDamageRange(value) {
  return Array.isArray(value) && value.length === 2 && typeof value[0] === "number" && typeof value[1] === "number";
}
function isHostWireImageFormat(value) {
  return typeof value === "string";
}
function isHostWireScrollRegions(value) {
  return Array.isArray(value) && value.every(isHostWireScrollRegion);
}
function isHostWireScrollRegion(value) {
  if (!value || typeof value !== "object")
    return !1;
  let region = value;
  return typeof region.id === "string" && isHostWireRect(region.rect) && isHostWireSize(region.offset) && isHostWireSize(region.content);
}
function isHostWireRect(value) {
  return Array.isArray(value) && value.length === 4 && value.every((entry) => typeof entry === "number");
}
function isHostWireSize(value) {
  return Array.isArray(value) && value.length === 2 && value.every((entry) => typeof entry === "number");
}
function isHostWireScalingMode(value) {
  return typeof value === "string";
}

// dist/src/normalizeWireTokens.js
function normalizeSemantics(value) {
  switch (value) {
    case "none":
    case "automatic":
    case "activate":
    case "edit":
      return value;
    default:
      return "automatic";
  }
}
function normalizePoliteness(value) {
  switch (value) {
    case "off":
    case "polite":
    case "assertive":
      return value;
    default:
      return "polite";
  }
}
function normalizeLiveRegion(value) {
  switch (value) {
    case "off":
    case "polite":
    case "assertive":
      return value;
    default:
      return;
  }
}
function isSupportedImageFormat(value) {
  return value === "png" || value === "jpeg" || value === "gif";
}

// dist/src/AccessibilityRequests.js
var AccessibilityRequests = class {
  now;
  next = 0n;
  outstanding = /* @__PURE__ */ new Map;
  constructor(now = () => performance.now()) {
    this.now = now;
  }
  issue(target) {
    if (this.prune(), this.next === 18446744073709551615n)
      throw Error("accessibility request IDs exhausted");
    let id = ++this.next;
    if (this.outstanding.size >= 256)
      this.outstanding.delete(this.outstanding.keys().next().value);
    return this.outstanding.set(id, {
      target,
      expires: this.now() + 30000
    }), id;
  }
  settle(response) {
    this.prune();
    let canonical = normalizeWireUInt64(response.requestID);
    if (canonical === void 0)
      return !1;
    let id = BigInt(canonical);
    if (this.outstanding.get(id)?.target !== response.target)
      return !1;
    return this.outstanding.delete(id), !0;
  }
  has(id) {
    return this.prune(), this.outstanding.has(id);
  }
  cancel(id) {
    this.outstanding.delete(id);
  }
  reset() {
    this.outstanding.clear();
  }
  retainTargets(targets) {
    for (let [id, request] of this.outstanding)
      if (!targets.has(request.target))
        this.outstanding.delete(id);
    this.prune();
  }
  prune() {
    let now = this.now();
    for (let [id, request] of this.outstanding)
      if (request.expires <= now)
        this.outstanding.delete(id);
  }
};

// dist/src/AccessibilitySelection.js
function presentSelection(element, node, synchronizeValue, interactive) {
  let selection = node.selection, selected = node.value?.type === "text" ? node.value.value : "", enabled = interactive && node.isEnabled !== !1 && node.properties?.readOnly !== !0, active = document.activeElement, ownedFocus = active instanceof HTMLElement && active !== element && element.contains(active), previous = new Map(Array.from(element.children, (child) => [child.dataset.optionId, child])), nativeSelect = element instanceof HTMLSelectElement;
  if (nativeSelect)
    element.size = selection.pattern === "menu" ? 1 : Math.max(2, Math.min(8, selection.options.length)), element.disabled = !enabled, element.tabIndex = enabled ? 0 : -1, element.required = node.properties?.required === !0, element.style.pointerEvents = "auto", element.removeAttribute("role");
  else
    element.setAttribute("role", "radiogroup"), element.setAttribute("aria-orientation", selection.pattern === "segmented" ? "horizontal" : "vertical"), element.tabIndex = -1;
  selection.options.forEach((option, index) => {
    let child = previous.get(option.id) ?? document.createElement(nativeSelect ? "option" : "input");
    if (previous.delete(option.id), child.dataset.optionId = option.id, nativeSelect) {
      let nativeOption = child;
      nativeOption.value = option.id, nativeOption.textContent = option.label, nativeOption.disabled = !enabled || !option.isEnabled;
    } else {
      let radio = child;
      if (radio.type = "radio", radio.name = element.id, radio.value = option.id, radio.id = `${element.id}-option-${Array.from(option.id, (c) => c.codePointAt(0).toString(16)).join("-")}`, radio.setAttribute("aria-label", option.label), radio.setAttribute("aria-posinset", String(index + 1)), radio.setAttribute("aria-setsize", String(selection.options.length)), radio.disabled = !enabled || !option.isEnabled, synchronizeValue)
        radio.checked = selected === option.id;
      radio.style.position = "absolute";
      let horizontal = selection.pattern === "segmented";
      if (radio.style.left = horizontal ? `${index * 100 / selection.options.length}%` : "0", radio.style.top = horizontal ? "0" : `${index * 100 / selection.options.length}%`, radio.style.width = horizontal ? `${100 / selection.options.length}%` : "100%", radio.style.height = horizontal ? "100%" : `${100 / selection.options.length}%`, option.rect) {
        let [x, y, width, height] = option.rect, [ownerX, ownerY, ownerWidth, ownerHeight] = node.rect;
        radio.style.left = `${(x - ownerX) * 100 / Math.max(1, ownerWidth)}%`, radio.style.top = `${(y - ownerY) * 100 / Math.max(1, ownerHeight)}%`, radio.style.width = `${width * 100 / Math.max(1, ownerWidth)}%`, radio.style.height = `${height * 100 / Math.max(1, ownerHeight)}%`;
      }
      radio.style.pointerEvents = option.rect ? "auto" : "none", radio.style.boxSizing = "border-box", radio.style.margin = "0";
    }
    if (element.children[index] !== child)
      element.insertBefore(child, element.children[index] ?? null);
  });
  for (let child of previous.values())
    child.remove();
  if (nativeSelect) {
    if (synchronizeValue)
      element.value = selected;
  } else {
    let radios = Array.from(element.querySelectorAll("input")), tabStop = radios.find((radio) => radio.checked && !radio.disabled) ?? radios.find((radio) => !radio.disabled);
    for (let radio of radios)
      radio.tabIndex = radio === tabStop ? 0 : -1;
    if (ownedFocus)
      (active instanceof HTMLInputElement && element.contains(active) && !active.disabled ? active : tabStop)?.focus({ preventScroll: !0 });
  }
}
function selectionFocusElement(element) {
  if (element.getAttribute("role") !== "radiogroup")
    return element;
  let active = document.activeElement;
  if (active instanceof HTMLElement && element.contains(active))
    return active;
  return element.querySelector("input[tabindex='0']") ?? element;
}

// dist/src/BrowserTextMirror.js
function sameMirror(a, b) {
  return a?.text === b?.text && a?.anchor === b?.anchor && a?.head === b?.head;
}
function documentMirror(node) {
  if (!node || node.role === "secureField")
    return;
  let text = node.value?.type === "text" ? node.value.value : "", [anchor, head] = node.textSelection ?? [text.length, text.length];
  return {
    text,
    anchor,
    head
  };
}
function nativeMirror(document2) {
  let { text, anchor, head } = document2;
  if (!text.includes("\r"))
    return document2;
  let normalized = (value) => value.replace(/\r\n?/g, `
`);
  return {
    text: normalized(text),
    anchor: normalized(text.slice(0, anchor)).length,
    head: normalized(text.slice(0, head)).length
  };
}
function documentOffset(text, offset2) {
  let index = text.indexOf(`\r
`);
  while (index !== -1 && index < offset2)
    offset2++, index = text.indexOf(`\r
`, index + 2);
  return offset2;
}
function selectionEdit(previous, selection) {
  let native = nativeMirror(previous);
  if (native.text !== selection.text || sameMirror(native, selection))
    return;
  return {
    phase: "selection",
    start: 0,
    end: 0,
    replacement: "",
    anchor: documentOffset(previous.text, selection.anchor),
    head: documentOffset(previous.text, selection.head)
  };
}
var segmenter2 = typeof Intl.Segmenter === "function" ? new Intl.Segmenter(void 0, { granularity: "grapheme" }) : void 0;
function changedSpan(before, after) {
  let { text, anchor, head } = before, start = Math.min(anchor, head), end = Math.max(anchor, head);
  if (after.length >= start + text.length - end && after.startsWith(text.slice(0, start)) && after.endsWith(text.slice(end)))
    return [start, end];
  if (!segmenter2)
    return [0, text.length];
  start = 0;
  while (start < text.length && text[start] === after[start])
    start++;
  end = text.length;
  let tail = after.length;
  while (end > start && tail > start && text[end - 1] === after[tail - 1])
    end--, tail--;
  let segments = segmenter2.segment(text);
  start = segments.containing(start)?.index ?? start;
  let last = segments.containing(end);
  if (last && last.index !== end)
    end = last.index + last.segment.length;
  return [start, end];
}
function committedEdit(previous, selection, phase) {
  let native = nativeMirror(previous);
  if (native.text === selection.text)
    return selectionEdit(previous, selection);
  let [lower, upper] = changedSpan(native, selection.text), start = documentOffset(previous.text, lower), end = documentOffset(previous.text, upper), replacement = selection.text.slice(lower, selection.text.length - native.text.length + upper), text = previous.text.slice(0, start) + replacement + previous.text.slice(end), typed = phase === "insert" && isEditingCharacter(replacement) && Math.min(previous.anchor, previous.head) === start && Math.max(previous.anchor, previous.head) === end;
  return {
    phase: phase === "paste" ? "paste" : typed ? "insert" : "commit",
    start,
    end,
    replacement,
    anchor: documentOffset(text, selection.anchor),
    head: documentOffset(text, selection.head)
  };
}
function replacingSelection(document2, replacement, phase) {
  let { anchor, head } = document2 ?? {
    anchor: 0,
    head: 0
  }, start = Math.min(anchor, head), end = Math.max(anchor, head), caret = start + replacement.length;
  return {
    start,
    end,
    replacement,
    anchor: caret,
    head: caret,
    phase
  };
}
function applyingEdit(document2, edit) {
  return {
    text: document2.text.slice(0, edit.start) + edit.replacement + document2.text.slice(edit.end),
    anchor: edit.anchor,
    head: edit.head
  };
}

// dist/src/AccessibilityTree.js
var AccessibilityTreeMounter = class {
  sendAction;
  openLink;
  editing;
  element;
  announcerElement;
  navigationElement;
  presentedEpoch;
  hasPresentedSession = !1;
  categorySelect;
  targetSelect;
  navigationGo;
  navigationGroups = /* @__PURE__ */ new Map;
  domIdentity = Array.from(crypto.getRandomValues(/* @__PURE__ */ new Uint32Array(4)), (part) => part.toString(16)).join("-");
  nodesById = /* @__PURE__ */ new Map;
  actionGroupsById = /* @__PURE__ */ new Map;
  previousLabelsById = /* @__PURE__ */ new Map;
  hasLiveRegionBaseline = !1;
  readingText = /* @__PURE__ */ new WeakMap;
  modelsById = /* @__PURE__ */ new Map;
  keysByElement = /* @__PURE__ */ new WeakMap;
  presenting = !1;
  requests = new AccessibilityRequests;
  pendingValues = /* @__PURE__ */ new Map;
  pendingTextRanges = /* @__PURE__ */ new WeakMap;
  pendingFocus;
  runtimeFocusedElement;
  pendingMenu;
  pendingMenuReturn;
  appliedAssistiveFocusGeneration = -1n;
  preedit;
  metrics;
  composing = /* @__PURE__ */ new WeakSet;
  textSelections = /* @__PURE__ */ new WeakMap;
  compositionCommits = /* @__PURE__ */ new WeakMap;
  nativeEchoes = /* @__PURE__ */ new WeakMap;
  get hasInteractiveControls() {
    return [...this.modelsById.values()].some((node) => this.isTabStop(node));
  }
  advanceFocus(backward) {
    let controls = [...this.element.querySelectorAll("[tabindex='0']")], current = controls.indexOf(document.activeElement);
    if (current < 0)
      return !1;
    let next = controls[current + (backward ? -1 : 1)];
    if (!next)
      return !1;
    return next.focus(), !0;
  }
  isTabStop(node) {
    return !!this.sendAction && !!node.actionTarget && node.isEnabled !== !1 && (!!node.actions?.includes("focus") || node.role === "tab" && !!node.actions?.includes("accessibilityFocus"));
  }
  enclosingMenu(node, models = this.modelsById) {
    let seen = /* @__PURE__ */ new Set, parent = node.parentId;
    while (parent && !seen.has(parent)) {
      seen.add(parent);
      let model = models.get(parent);
      if (model?.role === "menu")
        return model;
      parent = model?.parentId;
    }
  }
  menuItems(menu) {
    return [...this.modelsById.values()].filter((node) => this.enclosingMenu(node)?.id === menu.id && this.isTabStop(node));
  }
  focusControl(node) {
    let element = this.nodesById.get(node.id);
    if (!element || !node.actionTarget)
      return;
    if (element.focus({ preventScroll: !0 }), this.presenting && node.actions?.includes("focus")) {
      let requestID = this.requests.issue(node.actionTarget);
      this.pendingFocus = {
        id: node.id,
        requestID
      }, this.sendAction?.(node.actionTarget, { action: "focus" }, String(requestID));
    }
  }
  setMenuExpanded(trigger, expanded) {
    if (!trigger?.actionTarget || trigger.isEnabled === !1 || !trigger.actions?.includes("setValue"))
      return !1;
    return this.sendAction?.(trigger.actionTarget, {
      action: "setValue",
      value: {
        type: "boolean",
        value: expanded
      }
    }, String(this.requests.issue(trigger.actionTarget))), !0;
  }
  constructor(sendAction, openLink, editing) {
    this.sendAction = sendAction, this.openLink = openLink, this.editing = editing, this.navigationElement = document.createElement("details"), this.navigationElement.hidden = !0, this.navigationElement.className = "webhost-scene__content-navigation";
    let summary = document.createElement("summary");
    summary.textContent = "Navigate content";
    let categoryLabel = document.createElement("label");
    categoryLabel.textContent = "Content group ", this.categorySelect = document.createElement("select"), categoryLabel.append(this.categorySelect);
    let targetLabel = document.createElement("label");
    targetLabel.textContent = "Destination ", this.targetSelect = document.createElement("select"), targetLabel.append(this.targetSelect), this.navigationGo = document.createElement("button"), this.navigationGo.type = "button", this.navigationGo.textContent = "Go to content", this.navigationElement.append(summary, categoryLabel, targetLabel, this.navigationGo), this.categorySelect.addEventListener("change", () => this.refreshNavigationTargets()), this.navigationGo.addEventListener("click", () => {
      let node = this.modelsById.get(this.targetSelect.value), target = node ? this.nodesById.get(node.id) : void 0;
      if (!node?.actionTarget || !target || !node.actions?.includes("accessibilityFocus"))
        return;
      this.presenting = !0;
      try {
        target.focus();
      } finally {
        this.presenting = !1;
      }
      this.sendAction?.(node.actionTarget, { action: "accessibilityFocus" }, String(this.requests.issue(node.actionTarget)));
    }), this.element = document.createElement("div"), this.element.className = "webhost-scene__accessibility-tree", this.element.style.position = "absolute", this.element.style.inset = "0", this.element.style.opacity = "0", this.element.style.pointerEvents = "none", this.element.style.zIndex = "3", this.announcerElement = document.createElement("div"), this.announcerElement.className = "webhost-scene__accessibility-announcer", this.announcerElement.setAttribute("aria-atomic", "true"), this.announcerElement.setAttribute("aria-live", "polite"), applyScreenReaderOnlyStyle(this.announcerElement);
  }
  present(nodes, metrics, announcements = [], options = {}) {
    if (this.hasPresentedSession && this.presentedEpoch !== options.epoch)
      this.resetSession();
    this.metrics = metrics, this.presentedEpoch = options.epoch, this.hasPresentedSession = !0, this.presenting = !0;
    try {
      this.presentFrame(nodes, metrics, announcements, options);
    } finally {
      this.presenting = !1;
    }
  }
  presentFrame(nodes, metrics, announcements, options) {
    let activeBeforePresentation = document.activeElement, reviewedID = activeBeforePresentation ? this.keysByElement.get(activeBeforePresentation) : void 0, reviewedModel = reviewedID ? this.modelsById.get(reviewedID) : void 0, reviewedMenu = reviewedModel ? this.enclosingMenu(reviewedModel) : void 0, menuReturn = this.pendingMenuReturn ?? reviewedMenu?.properties?.labelledBy?.[0], visibleNodes = presentationNodes(nodes.filter((node) => !node.hidden)).map((node) => ({
      ...node,
      liveRegion: normalizeLiveRegion(node.liveRegion)
    })), normalizedAnnouncements = announcements.map((announcement) => ({
      ...announcement,
      politeness: normalizePoliteness(announcement.politeness)
    }));
    if (this.requests.retainTargets(new Set(visibleNodes.flatMap((node) => node.actionTarget ? [node.actionTarget] : []))), options.actionResponse)
      this.requests.settle(options.actionResponse);
    let previousById = this.nodesById, nextById = /* @__PURE__ */ new Map, modelsById = new Map(visibleNodes.map((node) => [node.id, node]));
    for (let node of visibleNodes) {
      let existing = previousById.get(node.id), tag = this.elementTag(node), previousModel = this.modelsById.get(node.id), reusable = existing?.tagName.toLowerCase() === tag && previousModel?.actionTarget === node.actionTarget && previousModel?.role === "secureField" === (node.role === "secureField") && previousModel?.selection?.pattern === node.selection?.pattern, element2 = reusable ? existing : this.createElement(node, tag);
      if (!reusable) {
        if (existing)
          this.clearEditable(existing);
        if (existing?.remove(), this.pendingValues.delete(node.id), this.pendingFocus?.id === node.id)
          this.pendingFocus = void 0;
      }
      this.applyNodeAttributes(element2, node, metrics, node.parentId ? modelsById.get(node.parentId) : void 0), nextById.set(node.id, element2);
    }
    for (let id of previousById.keys())
      if (!nextById.has(id)) {
        let removed = previousById.get(id);
        if (removed)
          this.clearEditable(removed), removed.remove();
        if (this.pendingValues.delete(id), this.actionGroupsById.get(id)?.remove(), this.actionGroupsById.delete(id), this.pendingFocus?.id === id)
          this.pendingFocus = void 0;
      }
    this.nodesById = nextById, this.modelsById = modelsById;
    for (let node of visibleNodes) {
      let element2 = nextById.get(node.id);
      if (element2)
        this.applyRelationships(element2, node, nextById);
    }
    let childOffsets = /* @__PURE__ */ new Map;
    for (let node of visibleNodes) {
      let element2 = nextById.get(node.id);
      if (!element2)
        continue;
      let container = (node.parentId ? nextById.get(node.parentId) : void 0) ?? this.element, offset2 = childOffsets.get(container) ?? 0;
      if (container.children[offset2] !== element2)
        container.insertBefore(element2, container.children[offset2] ?? null);
      let group = this.presentCustomActions(node, element2);
      if (group && container.children[offset2 + 1] !== group)
        container.insertBefore(group, container.children[offset2 + 1] ?? null);
      childOffsets.set(container, offset2 + (group ? 2 : 1));
    }
    let tabGroups = /* @__PURE__ */ new Map;
    for (let node of visibleNodes)
      if (node.role === "tab") {
        let group = tabGroups.get(node.parentId) ?? [];
        group.push(node), tabGroups.set(node.parentId, group);
      }
    for (let group of tabGroups.values()) {
      let enabled = group.filter((node) => this.isTabStop(node)), chosen = enabled.find((node) => this.nodesById.get(node.id) === activeBeforePresentation) ?? enabled.find((node) => node.properties?.selected) ?? enabled[0];
      for (let node of group) {
        let element2 = this.nodesById.get(node.id);
        if (element2)
          element2.tabIndex = node === chosen ? 0 : -1;
      }
      if ((options.synchronizeFocus ?? !0) && reviewedModel?.role === "tab" && reviewedModel.parentId === group[0]?.parentId && !enabled.some((node) => this.nodesById.get(node.id) === activeBeforePresentation) && chosen?.actionTarget && (!options.focusRequest || BigInt(options.focusRequest.generation) <= this.appliedAssistiveFocusGeneration))
        this.nodesById.get(chosen.id)?.focus({ preventScroll: !0 }), this.sendAction?.(chosen.actionTarget, { action: "accessibilityFocus" }, String(this.requests.issue(chosen.actionTarget)));
    }
    for (let menu of visibleNodes.filter((node) => node.role === "menu")) {
      let items = this.menuItems(menu), selected = items.find((node) => this.nodesById.get(node.id) === activeBeforePresentation) ?? items[0];
      for (let item of items) {
        let element2 = this.nodesById.get(item.id);
        if (element2)
          element2.tabIndex = item === selected ? 0 : -1;
      }
    }
    let newAppFocus = options.focusRequest && BigInt(options.focusRequest.generation) > this.appliedAssistiveFocusGeneration;
    if ((options.synchronizeFocus ?? !0) && !newAppFocus) {
      if (this.pendingMenu) {
        let trigger = this.modelsById.get(this.pendingMenu.trigger), menu = trigger?.properties?.controls?.map((id) => this.modelsById.get(id)).find((node) => node?.role === "menu");
        if (menu) {
          let items = this.menuItems(menu), destination = this.pendingMenu.last ? items.at(-1) : items[0];
          if (destination)
            this.focusControl(destination);
          this.pendingMenu = void 0;
        } else if (!trigger)
          this.pendingMenu = void 0;
      }
      if (menuReturn && (!reviewedID || !this.modelsById.has(reviewedID) || this.pendingMenuReturn)) {
        let trigger = this.modelsById.get(menuReturn);
        if (trigger?.properties?.expanded === !1 && this.isTabStop(trigger))
          this.focusControl(trigger), this.pendingMenuReturn = void 0;
      }
    }
    this.refreshNavigation(visibleNodes), this.announceLiveRegionChanges(visibleNodes, normalizedAnnouncements);
    let assistiveRequest = options.focusRequest, requestGeneration = assistiveRequest ? BigInt(assistiveRequest.generation) : void 0, applyAssistiveRequest = (options.synchronizeFocus ?? !0) && requestGeneration !== void 0 && requestGeneration > this.appliedAssistiveFocusGeneration;
    if (applyAssistiveRequest && assistiveRequest) {
      this.appliedAssistiveFocusGeneration = requestGeneration;
      let target = visibleNodes.find((node) => node.actionTarget === assistiveRequest.target);
      if (assistiveRequest.target !== void 0 && target)
        this.nodesById.get(target.id)?.focus({ preventScroll: !0 });
      else if (assistiveRequest.target === void 0 && this.element.contains(document.activeElement))
        document.activeElement?.blur();
    }
    let focused = visibleNodes.find((node) => node.isFocused), element = focused ? this.nodesById.get(focused.id) : void 0, pending = this.pendingFocus, focusAcknowledged = pending !== void 0 && !this.requests.has(pending.requestID), synchronize = focusAcknowledged ? this.nodesById.get(pending.id)?.contains(activeBeforePresentation) ?? !1 : element !== this.runtimeFocusedElement || element === activeBeforePresentation;
    if (this.runtimeFocusedElement = element, focusAcknowledged)
      this.pendingFocus = void 0;
    if ((options.synchronizeFocus ?? !0) && !applyAssistiveRequest && synchronize && element && this.pendingFocus === void 0) {
      let focusElement = selectionFocusElement(element);
      if (document.activeElement !== focusElement)
        focusElement.focus?.({ preventScroll: !0 });
    }
  }
  textInputAt(x, y) {
    return [...this.modelsById.values()].reverse().find((node) => {
      if (!node.actionTarget || node.hidden || node.isEnabled === !1 || ![
        "textField",
        "textEditor",
        "secureField"
      ].includes(node.role))
        return !1;
      let [left, top, width, height] = node.rect;
      return x >= left && x < left + width && y >= top && y < top + height;
    });
  }
  focusTextInput(node) {
    this.nodesById.get(node.id)?.focus({ preventScroll: !0 });
  }
  focusEditor() {
    let node = [...this.modelsById.values()].find((item) => this.editing?.matches(item.actionTarget));
    if (node)
      this.nodesById.get(node.id)?.focus({ preventScroll: !0 });
  }
  resetSession() {
    this.dismissPreedit(), this.presentedEpoch = void 0, this.hasPresentedSession = !1, this.requests.reset(), this.pendingMenu = void 0, this.pendingMenuReturn = void 0, this.hasLiveRegionBaseline = !1;
    for (let element of this.nodesById.values())
      this.clearEditable(element);
    this.nodesById.clear(), this.actionGroupsById.clear(), this.modelsById.clear(), this.previousLabelsById.clear(), this.pendingValues.clear(), this.pendingFocus = void 0, this.runtimeFocusedElement = void 0, this.appliedAssistiveFocusGeneration = -1n, this.element.replaceChildren(), this.announcerElement.replaceChildren(), this.refreshNavigation([]);
  }
  dispose() {
    this.resetSession(), this.navigationElement.remove();
  }
  refreshNavigation(nodes) {
    this.navigationGroups = /* @__PURE__ */ new Map;
    for (let node of nodes) {
      if (!node.label?.trim() || !node.actionTarget || !node.actions?.includes("accessibilityFocus"))
        continue;
      for (let category of node.navigationCategories ?? []) {
        let entries = this.navigationGroups.get(category) ?? [];
        entries.push(node), this.navigationGroups.set(category, entries);
      }
    }
    this.navigationElement.hidden = this.navigationGroups.size === 0, this.setNavigationOptions(this.categorySelect, [...this.navigationGroups.keys()].map((name) => [name, name])), this.refreshNavigationTargets();
  }
  refreshNavigationTargets() {
    let entries = this.navigationGroups.get(this.categorySelect.value) ?? [];
    this.setNavigationOptions(this.targetSelect, entries.map((node) => [node.id, node.label ?? ""])), this.navigationGo.disabled = entries.length === 0;
  }
  setNavigationOptions(select, entries) {
    if (select.options.length === entries.length && entries.every(([value, label], index) => select.options[index]?.value === value && select.options[index]?.textContent === label))
      return;
    let selected = select.value;
    if (select.replaceChildren(...entries.map(([value, label]) => {
      let option = document.createElement("option");
      return option.value = value, option.textContent = label, option;
    })), entries.some(([value]) => value === selected))
      select.value = selected;
  }
  clearEditable(element) {
    if (element.tagName === "INPUT" || element.tagName === "TEXTAREA")
      element.value = "";
    if (this.compositionCommits.delete(element), this.nativeEchoes.delete(element), this.composing.delete(element))
      this.dismissPreedit();
    this.textSelections.delete(element);
  }
  elementTag(node) {
    if (node.role === "link")
      return "a";
    if (node.selection && ["menu", "list"].includes(node.selection.pattern))
      return "select";
    if (!node.actionTarget || !this.sendAction)
      return "div";
    if (node.role === "stepper" && !node.actions?.includes("setValue"))
      return "div";
    if (node.role === "textEditor")
      return "textarea";
    if ([
      "textField",
      "secureField",
      "slider",
      "stepper"
    ].includes(node.role))
      return "input";
    return "div";
  }
  presentCustomActions(node, owner) {
    let names = node.actionTarget && this.sendAction && node.actions?.includes("custom") ? node.customActions ?? [] : [], group = this.actionGroupsById.get(node.id);
    if (!names.length) {
      group?.remove(), this.actionGroupsById.delete(node.id);
      return;
    }
    if (!group) {
      group = document.createElement("div"), group.setAttribute("role", "group"), this.actionGroupsById.set(node.id, group);
      for (let type of [
        "click",
        "pointerdown",
        "pointerup",
        "pointermove"
      ])
        group.addEventListener(type, (event) => event.stopPropagation());
      group.addEventListener("keydown", (event) => {
        if (event.key !== "Tab" && event.key !== "Escape")
          event.stopPropagation();
      });
    }
    group.setAttribute("aria-label", `${node.label ?? "Control"} actions`), group.style.cssText = owner.style.cssText;
    let editingActions = this.editing?.negotiated && (node.role === "textEditor" || node.role === "textField" || node.role === "secureField"), previous = new Map(Array.from(group.children, (child) => [child.textContent, child]));
    for (let [index, name] of names.entries()) {
      let button = previous.get(name);
      if (!button)
        button = document.createElement("button"), button.type = "button", button.textContent = name, button.addEventListener("click", (event) => {
          let current = this.modelsById.get(node.id);
          if (this.actionGroupsById.get(node.id) !== group || !current?.actionTarget || current.isEnabled === !1 || this.blocksCustomAction(current) || !current.customActions?.includes(name))
            return;
          if (this.editing?.matches(current.actionTarget))
            this.editing.clipboard.beginAction(event);
          this.sendAction?.(current.actionTarget, {
            action: "custom",
            name
          }, String(this.requests.issue(current.actionTarget)));
        });
      if (previous.delete(name), button.disabled = node.isEnabled === !1 || this.blocksCustomAction(node), button.tabIndex = button.disabled || editingActions ? -1 : 0, group.children[index] !== button)
        group.insertBefore(button, group.children[index] ?? null);
    }
    for (let button of previous.values())
      button.remove();
    return group;
  }
  blocksCustomAction(node) {
    if (node.properties?.readOnly !== !0)
      return !1;
    return !(this.editing?.negotiated && (node.role === "textEditor" || node.role === "textField") && node.actions?.includes("selectText") && !node.actions.includes("editText"));
  }
  createElement(node, tag) {
    let element = document.createElement(tag);
    if (element.id = `swifttui-a11y-${this.domIdentity}-${stableDOMId(node.id)}`, !node.actionTarget || !this.sendAction)
      return element;
    let control = {
      id: node.id,
      element,
      tag
    }, presentsSelection = !!node.selection;
    if (this.listenForFocus(control, presentsSelection), presentsSelection)
      return this.listenForNativeSelection(control), element;
    if (this.listenForActivation(control), element.addEventListener("keydown", (event) => this.handleKeyDown(control, event)), tag !== "div")
      this.listenForNativeEditing(control);
    return element;
  }
  currentModel(control) {
    return this.nodesById.get(control.id) === control.element ? this.modelsById.get(control.id) : void 0;
  }
  sendControlAction(control, request) {
    let model = this.currentModel(control);
    if (this.presenting || !model?.actionTarget || !acceptsAction(model, request.action))
      return;
    let requestID = this.requests.issue(model.actionTarget);
    this.trackReply(control, request.action, requestID);
    let target = model.actionTarget, send = () => this.sendAction?.(target, request, String(requestID));
    if (this.editing)
      this.editing.controlAction(model, request.action, String(requestID), send);
    else
      send();
  }
  trackReply(control, action, requestID) {
    if (action === "selectText")
      this.pendingTextRanges.set(control.element, requestID);
    else if (action === "setValue" || action === "editText")
      this.pendingTextRanges.delete(control.element), this.pendingValues.set(control.id, requestID);
    if (action === "focus" || action === "activate" && this.pendingFocus?.id === control.id) {
      if (this.pendingFocus)
        this.requests.cancel(this.pendingFocus.requestID);
      this.pendingFocus = {
        id: control.id,
        requestID
      };
    }
  }
  listenForFocus(control, presentsSelection) {
    let { element } = control;
    element.addEventListener(presentsSelection ? "focusin" : "focus", () => {
      this.sendControlAction(control, { action: "focus" }), this.sendControlAction(control, { action: "accessibilityFocus" });
    }), element.addEventListener(presentsSelection ? "focusout" : "blur", (event) => {
      if (presentsSelection && element.contains(event.relatedTarget))
        return;
      this.sendControlAction(control, { action: "accessibilityBlur" });
    });
  }
  listenForNativeSelection(control) {
    let { element } = control;
    keepPointerEventsLocal(element), element.addEventListener("change", (event) => {
      event.stopPropagation();
      let input = event.target, option = this.currentModel(control)?.selection?.options.find((option2) => option2.id === input.value);
      if (!option?.isEnabled || input instanceof HTMLInputElement && !input.checked)
        return;
      this.sendControlAction(control, {
        action: "setValue",
        value: {
          type: "text",
          value: option.id
        }
      });
    }), element.addEventListener("keydown", (event) => {
      if (event.key !== "Tab")
        event.stopPropagation();
    }), element.addEventListener("click", (event) => event.stopPropagation());
  }
  listenForActivation(control) {
    let { element, tag } = control;
    if (element.addEventListener("click", (event) => {
      if (event.stopPropagation(), tag === "a" && this.followLink(control, event))
        return;
      this.sendControlAction(control, { action: "activate" });
    }), tag === "a")
      keepPointerEventsLocal(element);
  }
  followLink(control, event) {
    let model = this.currentModel(control);
    if (model?.opensLink && model.isEnabled !== !1 && model.properties?.readOnly !== !0) {
      if (this.openLink && model.value?.type === "text")
        return event.preventDefault(), this.openLink(model.value.value), !0;
      if (control.element.hasAttribute("href"))
        return !0;
    }
    return event.preventDefault(), !1;
  }
  handleKeyDown(control, event) {
    let model = this.currentModel(control);
    if (this.isCompositionKey(control.element, event)) {
      event.stopPropagation();
      return;
    }
    if (!model)
      return;
    if (this.editing?.editor && this.editing.matches(model.actionTarget))
      this.reportNativeSelection(control);
    if (this.nativeEchoes.delete(control.element), this.editing?.key(event, model.actionTarget)) {
      this.suppressNativeEcho(control.element);
      return;
    }
    if (event.altKey || event.metaKey || event.ctrlKey || event.defaultPrevented || event.cancelable === !1) {
      event.stopPropagation();
      return;
    }
    if (event.key === "Tab")
      return;
    if (this.blockReadOnlyDeletion(model, event))
      return;
    if (event.shiftKey || this.editing?.negotiated && (model.role === "textEditor" || model.role === "textField" || model.role === "secureField")) {
      event.stopPropagation();
      return;
    }
    let menu = this.enclosingMenu(model);
    if (this.closeMenuOnKey(menu, event))
      return;
    if (event.key === "Escape")
      return;
    if (this.openMenuOnKey(model, event))
      return;
    if (this.moveWithinMenuOnKey(menu, model, event))
      return;
    if (this.clickAnchorOnEnter(control, event))
      return;
    if (this.moveBetweenTabsOnKey(model, event))
      return;
    this.handleControlKey(control, model, event);
  }
  isCompositionKey(element, event) {
    return this.composing.has(element) || event.isComposing || event.keyCode === 229 || event.key === "Dead" || event.key === "Process";
  }
  closeMenuOnKey(menu, event) {
    if (!menu || !["Escape", "ArrowLeft"].includes(event.key))
      return !1;
    let triggerID = menu.properties?.labelledBy?.[0];
    if (!triggerID || !this.setMenuExpanded(this.modelsById.get(triggerID), !1))
      return !1;
    return event.preventDefault(), event.stopPropagation(), this.pendingMenuReturn = triggerID, !0;
  }
  openMenuOnKey(model, event) {
    if (model.properties?.popup !== "menu" || ![
      "ArrowDown",
      "ArrowUp",
      "ArrowRight"
    ].includes(event.key))
      return !1;
    let opened = model.properties.expanded === !0;
    if (!opened && !this.setMenuExpanded(model, !0))
      return !1;
    event.preventDefault(), event.stopPropagation();
    let last = event.key === "ArrowUp", controlled = this.controlledMenu(model);
    if (opened && controlled) {
      let items = this.menuItems(controlled), destination = last ? items.at(-1) : items[0];
      if (destination)
        this.focusControl(destination);
    } else
      this.pendingMenu = {
        trigger: model.id,
        last
      };
    return !0;
  }
  controlledMenu(trigger) {
    return trigger.properties?.controls?.map((id) => this.modelsById.get(id)).find((node) => node?.role === "menu");
  }
  moveWithinMenuOnKey(menu, model, event) {
    if (!menu || ![
      "ArrowDown",
      "ArrowUp",
      "Home",
      "End"
    ].includes(event.key))
      return !1;
    event.preventDefault(), event.stopPropagation();
    let destination = this.moveRovingTabStop(this.menuItems(menu), model, event.key, "ArrowUp");
    if (destination)
      this.focusControl(destination);
    return !0;
  }
  clickAnchorOnEnter(control, event) {
    if (control.tag !== "a" || event.key !== "Enter")
      return !1;
    if (event.stopPropagation(), !control.element.hasAttribute("href"))
      event.preventDefault(), control.element.click();
    return !0;
  }
  moveBetweenTabsOnKey(model, event) {
    if (model.role !== "tab" || ![
      "ArrowLeft",
      "ArrowRight",
      "Home",
      "End"
    ].includes(event.key))
      return !1;
    event.preventDefault(), event.stopPropagation();
    let peers = [...this.modelsById.values()].filter((node) => node.role === "tab" && node.parentId === model.parentId && this.isTabStop(node)), destination = this.moveRovingTabStop(peers, model, event.key, "ArrowLeft");
    if (destination)
      this.nodesById.get(destination.id)?.focus();
    return !0;
  }
  moveRovingTabStop(peers, model, key, backwardKey) {
    let index = peers.findIndex((node) => node.id === model.id), destination = peers[rovingIndex(peers.length, index, key, backwardKey)];
    if (!destination)
      return;
    for (let peer of peers) {
      let target = this.nodesById.get(peer.id);
      if (target)
        target.tabIndex = peer === destination ? 0 : -1;
    }
    return destination;
  }
  blockReadOnlyDeletion(model, event) {
    if (model.properties?.readOnly !== !0 || event.key !== "Backspace" && event.key !== "Delete")
      return !1;
    return event.preventDefault(), event.stopPropagation(), !0;
  }
  handleControlKey(control, model, event) {
    if (control.tag !== "div" && event.key === "Enter" && model.role !== "textEditor")
      return;
    event.stopPropagation();
    let request = requestForKey(model, control.tag, event.key);
    if (request)
      event.preventDefault(), this.sendControlAction(control, request);
  }
  suppressNativeEcho(element, inputType, compositionText) {
    let token = {
      inputType,
      compositionText
    };
    this.nativeEchoes.set(element, token), setTimeout(() => {
      if (this.nativeEchoes.get(element) === token)
        this.nativeEchoes.delete(element);
    }, 0);
  }
  isNativeEcho(element, { inputType, data }) {
    let echo = this.nativeEchoes.get(element);
    if (!echo)
      return !1;
    return !echo.inputType || echo.inputType === inputType || echo.inputType === "insertCompositionText" && (inputType === "insertFromComposition" || inputType === "insertText" && (this.editing?.editor === "secureField" || !!data && data === echo.compositionText));
  }
  listenForNativeEditing(control) {
    let { element } = control, input = element, editing = this.editing, compositionEpoch, previousValue = "";
    element.addEventListener("blur", () => {
      if (this.composing.delete(element), this.nativeEchoes.delete(element), this.dismissPreedit(), previousValue = "", this.textSelections.delete(element), this.compositionCommits.delete(element), this.currentModel(control)?.role === "secureField")
        input.value = "";
    }), element.addEventListener("beforeinput", (event) => {
      let model = this.currentModel(control);
      if (!editing?.negotiated || !model?.actionTarget || this.composing.has(element))
        return;
      let before = event;
      if (this.isNativeEcho(element, before) || editing.beforeInput(model.actionTarget, before)) {
        if (before.cancelable)
          before.preventDefault();
        before.stopPropagation(), this.suppressNativeEcho(element, before.inputType);
      }
    });
    for (let operation of [
      "copy",
      "cut",
      "paste"
    ])
      element.addEventListener(operation, (event) => {
        event.stopPropagation();
        let model = this.currentModel(control);
        if (model?.role === "secureField" && operation !== "paste") {
          event.preventDefault();
          return;
        }
        if (!editing?.negotiated || !model?.actionTarget || !editing.matches(model.actionTarget) || !editing.editor || !event.cancelable)
          return;
        if (event.preventDefault(), this.reportNativeSelection(control), (operation === "paste" ? editing.clipboard.capturePaste(event) : editing.clipboard.consumedEvent(operation)) || this.composing.has(element))
          return;
        if (operation === "paste") {
          let text = event.clipboardData?.getData("text/plain");
          if (!text)
            return;
          if (editing.panelActive)
            editing.panelText(model.actionTarget, text, "paste");
          else
            editing.insert(model.actionTarget, text, "paste");
          this.suppressNativeEcho(element, "insertFromPaste");
        } else if (model.role !== "secureField" && !editing.panelActive) {
          if (editing.command(operation, model.actionTarget), operation === "cut")
            this.suppressNativeEcho(element, "deleteByCut");
        }
      });
    element.addEventListener("contextmenu", (event) => {
      let model = this.currentModel(control);
      if (!event.cancelable || !model?.actionTarget || !editing?.negotiated)
        return;
      if (event.stopPropagation(), model.role === "secureField" || editing.command("menu", model.actionTarget))
        event.preventDefault();
    }), element.addEventListener("selectionchange", () => this.reportNativeSelection(control)), element.addEventListener("compositionstart", () => {
      this.composing.add(element), this.nativeEchoes.delete(element), this.compositionCommits.delete(element), compositionEpoch = editing?.compositionEpoch(this.currentModel(control)?.actionTarget), previousValue = this.currentModel(control)?.role === "secureField" ? "" : input.value;
    }), element.addEventListener("compositionupdate", (event) => {
      let model = this.currentModel(control);
      if (this.composing.has(element) && model?.role !== "secureField" && editing?.matches(model?.actionTarget) && editing.caret)
        this.showPreedit(event.data, editing.caret);
    }), element.addEventListener("compositionend", (event) => {
      if (!this.composing.delete(element))
        return;
      this.dismissPreedit();
      let model = this.currentModel(control);
      if (!model)
        return;
      let text = event.data;
      if (compositionEpoch !== editing?.compositionEpoch(model.actionTarget) || editing?.negotiated && !text)
        this.restoreNative(control);
      else if (editing?.panelActive && model.actionTarget)
        editing.panelText(model.actionTarget, text, "commit"), this.restoreNative(control);
      else if (text && input.value === previousValue && editing?.negotiated && model.actionTarget)
        editing.insert(model.actionTarget, text, "commit");
      else
        this.commitNativeValue(control, "commit");
      if (previousValue = "", model.role !== "secureField")
        this.compositionCommits.set(element, input.value);
      this.suppressNativeEcho(element, "insertCompositionText", model.role === "secureField" ? void 0 : text);
    }), element.addEventListener("input", (event) => {
      let { inputType, isComposing } = event;
      if (this.composing.has(element) || isComposing)
        return;
      let previous = this.compositionCommits.get(element);
      if (this.compositionCommits.delete(element), previous !== void 0 && previous === input.value) {
        this.nativeEchoes.delete(element);
        return;
      }
      if (this.isNativeEcho(element, event)) {
        if (this.nativeEchoes.delete(element), editing?.negotiated)
          this.restoreNative(control);
        return;
      }
      let model = this.currentModel(control);
      if (model?.actionTarget && editing?.panelInput(model.actionTarget, event)) {
        this.restoreNative(control);
        return;
      }
      if (editing?.negotiated && (inputType === "historyUndo" || inputType === "historyRedo")) {
        if (model?.actionTarget)
          editing.command(inputType === "historyUndo" ? "undo" : "redo", model.actionTarget);
        this.restoreNative(control);
        return;
      }
      this.commitNativeValue(control, inputType === "insertText" ? "insert" : inputType === "insertFromPaste" || inputType === "insertFromDrop" ? "paste" : "commit");
    });
  }
  restoreNative(control) {
    let model = this.currentModel(control), input = control.element, mirror = this.editing?.projectedMirror(model?.actionTarget) ?? documentMirror(model);
    if (!mirror) {
      input.value = "";
      return;
    }
    let native = nativeMirror(mirror);
    input.value = native.text, input.setSelectionRange(Math.min(native.anchor, native.head), Math.max(native.anchor, native.head), native.head < native.anchor ? "backward" : "forward"), this.textSelections.set(control.element, native);
  }
  showPreedit(text, [x, y]) {
    if (!text || !this.metrics) {
      this.dismissPreedit();
      return;
    }
    let label = this.preedit ?? document.createElement("span");
    if (!this.preedit)
      this.preedit = label, label.setAttribute("aria-hidden", "true"), label.className = "webhost-scene__preedit", this.element.parentElement?.append(label);
    let { cellWidth, cellHeight } = this.metrics;
    label.textContent = text, Object.assign(label.style, {
      position: "absolute",
      zIndex: "4",
      pointerEvents: "none",
      left: `${(this.element.offsetLeft || 0) + x * cellWidth}px`,
      top: `${(this.element.offsetTop || 0) + y * cellHeight}px`,
      lineHeight: `${cellHeight}px`,
      whiteSpace: "pre",
      color: "CanvasText",
      backgroundColor: "Canvas",
      textDecoration: "underline"
    });
  }
  dismissPreedit() {
    this.preedit?.remove(), this.preedit = void 0;
  }
  commitNativeValue(control, phase) {
    let model = this.currentModel(control);
    if (!model)
      return;
    let input = control.element, value = input.value;
    if (model.role === "slider" || model.role === "stepper") {
      let number = Number(value);
      if (value !== "" && Number.isFinite(number))
        this.sendControlAction(control, {
          action: "setValue",
          value: {
            type: "number",
            value: number
          }
        });
    } else if (this.editing?.negotiated && model.actionTarget && (model.role === "textEditor" || model.role === "textField" || model.role === "secureField")) {
      let selection = nativeTextSelection(input);
      if (this.editing.nativeEdit(model.actionTarget, selection, phase), model.role === "secureField")
        input.value = "";
      else
        this.textSelections.set(control.element, selection);
    } else if (model.actions?.includes("editText")) {
      let selection = nativeTextSelection(input);
      this.textSelections.set(control.element, selection), this.sendControlAction(control, {
        action: "editText",
        ...selection
      });
    } else
      this.sendControlAction(control, {
        action: "setValue",
        value: {
          type: "text",
          value
        }
      });
  }
  reportNativeSelection(control) {
    let { element } = control, model = this.currentModel(control);
    if (this.presenting || this.composing.has(element) || this.editing?.panelActive || document.activeElement !== element || !model?.actions?.includes("selectText"))
      return;
    let selection = nativeTextSelection(element), previous = this.textSelections.get(element);
    if (previous?.text === selection.text && previous.anchor === selection.anchor && previous.head === selection.head)
      return;
    if (this.textSelections.set(element, selection), this.editing?.negotiated && model.actionTarget)
      this.editing.nativeEdit(model.actionTarget, selection, "selection");
    else
      this.sendControlAction(control, {
        action: "selectText",
        ...selection
      });
  }
  applyNodeAttributes(element, node, metrics, parent) {
    if (element.dataset.accessibilityId = node.wireId, this.keysByElement.set(element, node.id), element.tabIndex = this.isTabStop(node) ? 0 : -1, element.tagName === "A") {
      element.setAttribute("target", "_blank"), element.setAttribute("rel", "noopener noreferrer");
      let destination = node.value?.type === "text" ? node.value.value : void 0;
      setOrRemoveAttribute(element, "href", node.isEnabled !== !1 ? safeLinkDestination(destination) : void 0), element.style.pointerEvents = "auto";
    }
    if (node.isAccessibilityFocused)
      element.dataset.accessibilityFocused = "true";
    else
      delete element.dataset.accessibilityFocused;
    let properties = node.properties, role = node.role === "alert" && properties?.modal ? { role: "alertdialog" } : roleMapping(node.role);
    if (properties?.headingLevel !== void 0)
      role.role = "heading", role.level = properties.headingLevel;
    else if (role.role !== "heading" && properties?.textKind !== void 0)
      role.role = properties.textKind === "plain" ? "generic" : properties.textKind === "quotation" ? "blockquote" : properties.textKind;
    setOrRemoveAttribute(element, "role", node.role === "secureField" && element.tagName === "INPUT" ? void 0 : role.role), setOrRemoveAttribute(element, "aria-level", role.level !== void 0 ? String(role.level) : properties?.level?.toString());
    let structuredText = properties?.textKind !== void 0 || role.role === "heading";
    setOrRemoveAttribute(element, "aria-label", structuredText ? void 0 : node.label || void 0);
    let text = this.readingText.get(element);
    if (element.style.userSelect = structuredText ? "text" : "", element.style.setProperty("-webkit-user-select", structuredText ? "text" : ""), structuredText)
      if (text) {
        if (text.data !== (node.label ?? ""))
          text.data = node.label ?? "";
      } else {
        let content = document.createTextNode(node.label ?? "");
        this.readingText.set(element, content), element.prepend(content);
      }
    else if (text)
      text.remove(), this.readingText.delete(element);
    if (setOrRemoveAttribute(element, "aria-description", [!supportsValueText(node.role) && node.role !== "secureField" ? properties?.valueDescription : void 0, properties?.description ?? node.hint].filter(Boolean).join("; ") || void 0), setOrRemoveAttribute(element, "lang", properties?.language), setOrRemoveAttribute(element, "aria-haspopup", properties?.popup), setOrRemoveAttribute(element, "aria-modal", properties?.modal?.toString()), setOrRemoveAttribute(element, "aria-live", node.liveRegion || void 0), node.isFocused)
      element.dataset.focused = "true";
    else
      delete element.dataset.focused;
    if (setOrRemoveAttribute(element, "aria-disabled", node.isEnabled === !1 ? "true" : void 0), setOrRemoveAttribute(element, "aria-pressed", node.role === "button" && properties?.expanded === void 0 && node.value?.type === "boolean" ? String(node.value.value) : void 0), setOrRemoveAttribute(element, "aria-checked", ["toggle", "custom(menuitemcheckbox)"].includes(node.role) && node.value?.type === "boolean" ? String(node.value.value) : void 0), setOrRemoveAttribute(element, "aria-expanded", properties?.expanded !== void 0 ? String(properties.expanded) : node.role === "disclosureGroup" && node.value?.type === "boolean" ? String(node.value.value) : void 0), setOrRemoveAttribute(element, "aria-valuenow", node.value?.type === "number" ? String(node.value.value) : void 0), setOrRemoveAttribute(element, "aria-valuemin", node.valueMin === void 0 ? void 0 : String(node.valueMin)), setOrRemoveAttribute(element, "aria-valuemax", node.valueMax === void 0 ? void 0 : String(node.valueMax)), setOrRemoveAttribute(element, "aria-selected", properties?.selected?.toString()), setOrRemoveAttribute(element, "aria-required", properties?.required?.toString()), setOrRemoveAttribute(element, "aria-invalid", properties?.invalid?.toString()), setOrRemoveAttribute(element, "aria-busy", properties?.busy?.toString()), setOrRemoveAttribute(element, "aria-readonly", properties?.readOnly?.toString()), setOrRemoveAttribute(element, "aria-valuetext", !supportsValueText(node.role) || node.selection ? void 0 : properties?.valueDescription?.toString()), setOrRemoveAttribute(element, "aria-posinset", properties?.positionInSet?.toString()), setOrRemoveAttribute(element, "aria-setsize", properties?.setSize?.toString()), setOrRemoveAttribute(element, "aria-rowindex", properties?.rowIndex?.toString()), setOrRemoveAttribute(element, "aria-colindex", properties?.columnIndex?.toString()), setOrRemoveAttribute(element, "aria-rowcount", properties?.rowCount?.toString()), setOrRemoveAttribute(element, "aria-colcount", properties?.columnCount?.toString()), setOrRemoveAttribute(element, "aria-rowspan", properties?.rowSpan?.toString()), setOrRemoveAttribute(element, "aria-colspan", properties?.columnSpan?.toString()), setOrRemoveAttribute(element, "aria-sort", properties?.sort?.toString()), element.tagName === "INPUT" || element.tagName === "TEXTAREA") {
      let input = element;
      if (element.tagName === "INPUT")
        input.type = node.role === "secureField" ? "password" : node.role === "slider" ? "range" : node.role === "stepper" ? "number" : "text";
      input.disabled = node.isEnabled === !1, input.readOnly = properties?.readOnly === !0 && !(this.editing?.panelActive && this.editing.matches(node.actionTarget)), input.required = properties?.required === !0, setOrRemoveAttribute(element, "min", node.valueMin === void 0 ? void 0 : String(node.valueMin)), setOrRemoveAttribute(element, "max", node.valueMax === void 0 ? void 0 : String(node.valueMax)), setOrRemoveAttribute(element, "step", node.valueStep === void 0 ? void 0 : String(node.valueStep));
      let sourceMirror = this.editing?.negotiated && (node.role === "textField" || node.role === "textEditor") ? documentMirror(node) : void 0, native = sourceMirror && nativeMirror(sourceMirror), value = native?.text ?? (node.value ? String(node.value.value) : ""), pending = this.pendingValues.get(node.id);
      if (!this.composing.has(element) && !this.editing?.preservesNativeValue(node.actionTarget) && (pending === void 0 || !this.requests.has(pending))) {
        this.pendingValues.delete(node.id);
        let previous = nativeTextSelection(input);
        if (node.role !== "secureField" && input.value !== value)
          this.pendingTextRanges.delete(element), this.compositionCommits.delete(element), input.value = value;
        let range = this.pendingTextRanges.get(element);
        if (input.selectionStart !== null && (range === void 0 || !this.requests.has(range))) {
          this.pendingTextRanges.delete(element);
          let [anchor, head] = native ? [native.anchor, native.head] : node.textSelection ?? [previous.anchor, previous.head], boundedAnchor = Math.min(anchor, input.value.length), boundedHead = Math.min(head, input.value.length);
          if (input.selectionStart !== Math.min(boundedAnchor, boundedHead) || input.selectionEnd !== Math.max(boundedAnchor, boundedHead) || boundedAnchor !== boundedHead && input.selectionDirection !== (boundedHead < boundedAnchor ? "backward" : "forward"))
            input.setSelectionRange(Math.min(boundedAnchor, boundedHead), Math.max(boundedAnchor, boundedHead), boundedHead < boundedAnchor ? "backward" : "forward");
          if (node.role !== "secureField")
            this.textSelections.set(element, nativeTextSelection(input));
        }
      }
    }
    if (node.selection) {
      let pending = this.pendingValues.get(node.id), synchronizeValue = pending === void 0 || !this.requests.has(pending);
      if (synchronizeValue)
        this.pendingValues.delete(node.id);
      presentSelection(element, node, synchronizeValue, this.isTabStop(node) && !!node.actions?.includes("setValue"));
    }
    let [x, y, width, height] = node.rect, [parentX, parentY] = parent?.rect ?? [0, 0];
    element.style.position = "absolute", element.style.left = `${(x - parentX) * metrics.cellWidth}px`, element.style.top = `${(y - parentY) * metrics.cellHeight}px`, element.style.width = `${Math.max(1, width) * metrics.cellWidth}px`, element.style.height = `${Math.max(1, height) * metrics.cellHeight}px`, element.style.boxSizing = "border-box", element.style.margin = "0", element.style.padding = "0", element.style.border = "0", element.style.minWidth = "0", element.style.minHeight = "0";
  }
  applyRelationships(element, node, elements) {
    let properties = node.properties, references = (ids) => {
      let resolved = [...new Set(ids ?? [])].filter((id) => id !== node.id && elements.has(id)).map((id) => elements.get(id).id);
      return resolved.length ? resolved.join(" ") : void 0;
    };
    setOrRemoveAttribute(element, "aria-labelledby", references(properties?.labelledBy)), setOrRemoveAttribute(element, "aria-describedby", references(properties?.describedBy)), setOrRemoveAttribute(element, "aria-errormessage", references(properties?.errorMessage)), setOrRemoveAttribute(element, "aria-controls", references(properties?.controls)), setOrRemoveAttribute(element, "aria-owns", references(properties?.owns)), setOrRemoveAttribute(element, "aria-flowto", references(properties?.flowTo)), setOrRemoveAttribute(element, "aria-activedescendant", references(properties?.activeDescendant === void 0 ? void 0 : [properties.activeDescendant]));
  }
  announceLiveRegionChanges(nodes, announcements) {
    let candidates = nodes.filter((node) => node.liveRegion && node.liveRegion !== "off" && node.label), currentLabelsById = new Map(candidates.map((node) => [node.id, node.label ?? ""])), imperativeAssertive = announcements.filter((announcement) => announcement.politeness === "assertive"), imperativePolite = announcements.filter((announcement) => announcement.politeness === "polite");
    if (!this.hasLiveRegionBaseline) {
      this.previousLabelsById = currentLabelsById, this.hasLiveRegionBaseline = !0, this.publishAnnouncements([], imperativeAssertive, [], imperativePolite);
      return;
    }
    let changed = candidates.filter((node) => {
      let previous = this.previousLabelsById.get(node.id);
      return previous !== void 0 && previous !== node.label;
    });
    this.previousLabelsById = currentLabelsById;
    let assertive = changed.filter((node) => node.liveRegion === "assertive"), polite = changed.filter((node) => node.liveRegion === "polite");
    this.publishAnnouncements(assertive, imperativeAssertive, polite, imperativePolite);
  }
  publishAnnouncements(assertive, imperativeAssertive, polite, imperativePolite) {
    let ordered = [
      ...assertive,
      ...imperativeAssertive,
      ...polite,
      ...imperativePolite
    ];
    if (ordered.length === 0)
      return;
    let politeness = assertive.length > 0 || imperativeAssertive.length > 0 ? "assertive" : "polite";
    this.announcerElement.setAttribute("aria-live", politeness);
    let message = ordered.map((entry) => {
      if ("message" in entry)
        return entry.message;
      return entry.label ?? "";
    }).join(`
`);
    if (!message.trim()) {
      this.announcerElement.replaceChildren();
      return;
    }
    let content = document.createElement("img");
    content.setAttribute("alt", message), content.setAttribute("aria-label", message), this.announcerElement.replaceChildren(content);
  }
};
function acceptsAction(node, action) {
  let semanticFocus = action === "accessibilityFocus" || action === "accessibilityBlur";
  if (node.isEnabled === !1 && !semanticFocus)
    return !1;
  if (node.properties?.readOnly === !0 && action !== "focus" && action !== "selectText" && !semanticFocus)
    return !1;
  return !!node.actions?.includes(action);
}
function requestForKey(node, tag, key) {
  return stepRequest(node, key) ?? rangeEndRequest(node, key) ?? activationRequest(tag, key);
}
function stepRequest(node, key) {
  if (node.actions?.includes("increment") && ["ArrowRight", "ArrowUp"].includes(key))
    return { action: "increment" };
  if (node.actions?.includes("decrement") && ["ArrowLeft", "ArrowDown"].includes(key))
    return { action: "decrement" };
}
function rangeEndRequest(node, key) {
  if (node.role !== "slider" && node.role !== "stepper")
    return;
  if (key !== "Home" && key !== "End")
    return;
  let value = key === "Home" ? node.valueMin : node.valueMax;
  return value === void 0 ? void 0 : {
    action: "setValue",
    value: {
      type: "number",
      value
    }
  };
}
function activationRequest(tag, key) {
  return tag === "div" && (key === "Enter" || key === " ") ? { action: "activate" } : void 0;
}
function rovingIndex(count, index, key, backwardKey) {
  if (key === "Home")
    return 0;
  if (key === "End")
    return count - 1;
  return (index + (key === backwardKey ? -1 : 1) + count) % count;
}
function keepPointerEventsLocal(element) {
  for (let type of [
    "pointerdown",
    "pointerup",
    "pointermove"
  ])
    element.addEventListener(type, (event) => event.stopPropagation());
}
function supportsValueText(role) {
  return [
    "slider",
    "stepper",
    "progressBar",
    "scrollBar",
    "meter"
  ].includes(role);
}
function safeLinkDestination(destination) {
  if (!destination)
    return;
  try {
    let url = new URL(destination);
    return [
      "http:",
      "https:",
      "mailto:",
      "tel:"
    ].includes(url.protocol) ? url.href : void 0;
  } catch {
    return;
  }
}
function setOrRemoveAttribute(element, name, value) {
  if (value === void 0) {
    element.removeAttribute(name);
    return;
  }
  element.setAttribute(name, value);
}
function applyScreenReaderOnlyStyle(element) {
  element.style.position = "absolute", element.style.left = "0", element.style.top = "0", element.style.width = "1px", element.style.height = "1px", element.style.overflow = "hidden", element.style.clipPath = "inset(50%)", element.style.whiteSpace = "nowrap", element.style.userSelect = "none";
}
function roleMapping(role) {
  let heading = /^heading\(level: ([0-9]+)\)$/.exec(role);
  if (heading)
    return {
      role: "heading",
      level: Math.max(1, Math.min(6, Number(heading[1])))
    };
  let custom = /^custom\((.+)\)$/.exec(role);
  if (custom)
    return { role: custom[1] };
  switch (role) {
    case "alert":
    case "button":
    case "cell":
    case "checkbox":
    case "grid":
    case "group":
    case "link":
    case "list":
    case "menu":
    case "region":
    case "separator":
    case "slider":
    case "status":
    case "tab":
    case "table":
    case "timer":
      return { role };
    case "columnHeader":
      return { role: "columnheader" };
    case "confirmationDialog":
    case "popover":
    case "sheet":
      return { role: "dialog" };
    case "disclosureGroup":
    case "scrollView":
    case "scrollViewWithIndicators":
    case "section":
      return { role: "region" };
    case "image":
      return { role: "img" };
    case "menuItem":
      return { role: "menuitem" };
    case "picker":
      return { role: "combobox" };
    case "progressBar":
      return { role: "progressbar" };
    case "rowHeader":
      return { role: "rowheader" };
    case "secureField":
    case "textEditor":
    case "textField":
      return { role: "textbox" };
    case "stepper":
      return { role: "spinbutton" };
    case "tabPanel":
      return { role: "tabpanel" };
    case "tableRow":
      return { role: "row" };
    case "tabView":
      return { role: "tablist" };
    case "toggle":
      return { role: "checkbox" };
    default:
      return { role: "group" };
  }
}
var presentationKeySeparator = "\x1F";
function presentationNodes(nodes) {
  let used = /* @__PURE__ */ new Set, keysByWireId = /* @__PURE__ */ new Map, keys = nodes.map((node) => {
    let base = node.actionTarget === void 0 ? node.id : `${node.id}${presentationKeySeparator}${node.actionTarget}`, key = base;
    for (let occurrence = 1;used.has(key); occurrence++)
      key = `${base}${presentationKeySeparator}#${occurrence}`;
    used.add(key);
    let group = keysByWireId.get(node.id);
    if (group)
      group.push(key);
    else
      keysByWireId.set(node.id, [key]);
    return key;
  }), unique = (id) => {
    let group = keysByWireId.get(id);
    return group?.length === 1 ? group[0] : group ? void 0 : id;
  }, references = (ids) => ids?.flatMap((id) => unique(id) ?? []), preceding = /* @__PURE__ */ new Map;
  return nodes.map((node, index) => {
    let key = keys[index] ?? node.id, parentId = node.parentId === void 0 ? void 0 : preceding.get(node.parentId) ?? keysByWireId.get(node.parentId)?.[0] ?? node.parentId;
    preceding.set(node.id, key);
    let properties = node.properties && {
      ...node.properties,
      labelledBy: references(node.properties.labelledBy),
      describedBy: references(node.properties.describedBy),
      errorMessage: references(node.properties.errorMessage),
      controls: references(node.properties.controls),
      owns: references(node.properties.owns),
      flowTo: references(node.properties.flowTo),
      activeDescendant: node.properties.activeDescendant === void 0 ? void 0 : unique(node.properties.activeDescendant)
    };
    return {
      ...node,
      id: key,
      parentId,
      properties,
      wireId: node.id
    };
  });
}
function stableDOMId(id) {
  return Array.from(id, (character) => character.codePointAt(0).toString(16)).join("-");
}
function nativeTextSelection(input) {
  let start = input.selectionStart ?? input.value.length, end = input.selectionEnd ?? input.value.length;
  return {
    text: input.value,
    anchor: input.selectionDirection === "backward" ? end : start,
    head: input.selectionDirection === "backward" ? start : end
  };
}

// dist/src/InputEventEncoder.js
var DOM_DELTA_LINE = 1, DOM_DELTA_PAGE = 2, noWheelTravel = {
  travel: 0,
  unitsPerCell: 1
}, InputEventEncoder = class {
  editingInputV2 = !1;
  wheelCarryX = noWheelTravel;
  wheelCarryY = noWheelTravel;
  encodeKey(event) {
    if (event.metaKey || nativeCompositionKey(event))
      return;
    let key = keyInputFromKeyboardEvent(event);
    if (!key)
      return;
    return encodeKeyInputMessage({
      ...key,
      modifiers: modifierMask(event)
    });
  }
  encodePaste(text) {
    return encodePasteInputMessage(text);
  }
  pointerSample(event) {
    if (!this.editingInputV2)
      return;
    return {
      id: Math.max(0, event.pointerId ?? 0),
      count: Math.min(255, Math.max(0, event.detail || 0)),
      touch: event.pointerType === "touch"
    };
  }
  encodePointerDown(location, button, event, geometryRevision, viewportRevision) {
    return encodeMouseInputMessage({
      kind: "down",
      x: location.x,
      y: location.y,
      button,
      pointer: this.pointerSample(event),
      modifiers: modifierMask(event)
    }, geometryRevision, viewportRevision);
  }
  encodePointerUp(location, button, event, geometryRevision, viewportRevision) {
    return encodeMouseInputMessage({
      kind: "up",
      x: location.x,
      y: location.y,
      button,
      pointer: this.pointerSample(event),
      modifiers: modifierMask(event)
    }, geometryRevision, viewportRevision);
  }
  encodePointerCancel(location, geometryRevision, viewportRevision, pointerID = 0) {
    return encodeMouseInputMessage({
      kind: "cancelled",
      x: location.x,
      y: location.y,
      pointer: this.editingInputV2 ? {
        id: Math.max(0, pointerID),
        count: 0,
        touch: !1
      } : void 0
    }, geometryRevision, viewportRevision);
  }
  encodePointerMove(location, button, event, geometryRevision, viewportRevision) {
    return encodeMouseInputMessage({
      kind: event.buttons ? "dragged" : "moved",
      x: location.x,
      y: location.y,
      button,
      pointer: this.pointerSample(event),
      modifiers: modifierMask(event)
    }, geometryRevision, viewportRevision);
  }
  encodeWheel(location, event, metrics, geometryRevision, viewportRevision) {
    let mode = event.deltaMode, [deltaX, carryX] = wholeWheelCells(this.wheelCarryX, wheelTravel(event.deltaX, mode, metrics.cellWidth, metrics.columns)), [deltaY, carryY] = wholeWheelCells(this.wheelCarryY, wheelTravel(event.deltaY, mode, metrics.cellHeight, metrics.rows));
    if (this.wheelCarryX = carryX, this.wheelCarryY = carryY, deltaX === 0 && deltaY === 0)
      return;
    return encodeMouseInputMessage({
      kind: "scrolled",
      x: location.x,
      y: location.y,
      deltaX,
      deltaY,
      pointer: this.editingInputV2 ? {
        id: 0,
        count: 0,
        touch: !1
      } : void 0,
      modifiers: modifierMask(event)
    }, geometryRevision, viewportRevision);
  }
  observeUnforwardedWheel(event) {
    this.wheelCarryX = droppingReversedCarry(this.wheelCarryX, event.deltaX), this.wheelCarryY = droppingReversedCarry(this.wheelCarryY, event.deltaY);
  }
  pointerButton(button) {
    return pointerButton(button);
  }
};
function keyInputFromKeyboardEvent(event) {
  switch (event.key) {
    case "Enter":
      return { key: "return" };
    case " ":
      return { key: "space" };
    case "Tab":
      return { key: "tab" };
    case "ArrowLeft":
      return { key: "arrowLeft" };
    case "ArrowRight":
      return { key: "arrowRight" };
    case "ArrowUp":
      return { key: "arrowUp" };
    case "ArrowDown":
      return { key: "arrowDown" };
    case "Backspace":
      return { key: "backspace" };
    case "Escape":
      return { key: "escape" };
    case "Home":
      return { key: "home" };
    case "End":
      return { key: "end" };
    case "Delete":
      return { key: "delete" };
    case "Insert":
      return { key: "insert" };
    case "PageUp":
      return { key: "pageUp" };
    case "PageDown":
      return { key: "pageDown" };
    default:
      if (/^F(?:[1-9]|1[0-9]|2[0-4])$/.test(event.key))
        return { key: event.key.toLowerCase() };
      if (!isEditingCharacter(event.key))
        return;
      return {
        key: "character",
        character: event.key
      };
  }
}
function nativeCompositionKey(event) {
  return event.isComposing || event.key === "Enter" && event.keyCode === 229 || event.key === "Dead" || event.key === "Process" || event.getModifierState?.("AltGraph") && isEditingCharacter(event.key);
}
function browserKey(event, convention) {
  if (event.defaultPrevented || event.cancelable === !1 || nativeCompositionKey(event))
    return;
  let key = keyInputFromKeyboardEvent(event);
  if (!key || reservedBrowserKey(event, convention))
    return;
  if (convention === "apple" && event.altKey && !event.ctrlKey && !event.metaKey && (key.key === "character" || key.key === "space"))
    return;
  let modifiers = modifierMask(event), alternate = key.key === "character" && modifiers > 1 && /^Key[A-Z]$/.test(event.code) ? event.code.slice(3).toLowerCase() : void 0;
  return {
    ...key,
    modifiers,
    phase: event.repeat ? "repeat" : "press",
    ...alternate && alternate !== key.character ? { alternate } : {},
    ...event.getModifierState?.("CapsLock") ? { capsLock: !0 } : {},
    ...event.getModifierState?.("NumLock") ? { numLock: !0 } : {}
  };
}
function capturedShortcut(capture2, key) {
  let character = key.character, primary = character && key.modifiers > 1 && /^[A-Z]$/.test(character) ? character.toLowerCase() : character, find = (value) => capture2.find((binding) => binding.modifiers === key.modifiers && binding.key === key.key && binding.character === value);
  return find(primary) ?? (key.alternate === void 0 ? void 0 : find(key.alternate));
}
function reservedBrowserKey(event, convention) {
  let logical = event.key.toLowerCase(), key = (logical.codePointAt(0) ?? 0) > 127 && /^Key[A-Z]$/.test(event.code) ? event.code.slice(3).toLowerCase() : logical;
  if ([
    "f5",
    "f6",
    "f11",
    "f12"
  ].includes(key))
    return !0;
  if (event.altKey && ([
    "f4",
    "tab",
    "escape"
  ].includes(key) || convention !== "apple" && ["arrowleft", "arrowright"].includes(key)))
    return !0;
  if (event.ctrlKey && [
    "tab",
    "pageup",
    "pagedown",
    "escape"
  ].includes(key))
    return !0;
  if (event.ctrlKey && event.altKey && key === "delete")
    return !0;
  if (event.metaKey && ([
    "m",
    "escape",
    "`",
    "~"
  ].includes(key) || event.ctrlKey && key === "f"))
    return !0;
  if (!event.metaKey && !(event.ctrlKey && convention !== "apple"))
    return !1;
  return [
    "tab",
    " ",
    "q",
    "w",
    "t",
    "n",
    "r",
    "l",
    "h",
    "j",
    "d",
    "u",
    "o",
    "p",
    "[",
    "]",
    "{",
    "}",
    "=",
    "+",
    "-",
    "_",
    ",",
    "."
  ].includes(key) || /^[0-9]$/.test(key) || event.shiftKey && [
    "i",
    "c",
    "b"
  ].includes(key) || event.altKey && [
    "i",
    "j",
    "c"
  ].includes(key);
}
function pointerButton(button) {
  switch (button) {
    case 1:
      return "middle";
    case 2:
      return "secondary";
    default:
      return "primary";
  }
}
function modifierMask(event) {
  let mask = 0;
  if (event.shiftKey)
    mask |= 1;
  if (event.altKey)
    mask |= 2;
  if (event.ctrlKey)
    mask |= 4;
  if (event.metaKey)
    mask |= 8;
  return mask;
}
function wheelTravel(delta, mode, pitch, extent) {
  if (!Number.isFinite(delta) || delta === 0)
    return;
  switch (mode) {
    case DOM_DELTA_LINE:
      return {
        travel: delta,
        unitsPerCell: 1
      };
    case DOM_DELTA_PAGE:
      return {
        travel: delta * (Number.isFinite(extent) && extent >= 1 ? extent : 1),
        unitsPerCell: 1
      };
    default:
      return Number.isFinite(pitch) && pitch > 0 ? {
        travel: delta,
        unitsPerCell: pitch
      } : {
        travel: Math.sign(delta),
        unitsPerCell: 1
      };
  }
}
function wholeWheelCells(carry, next) {
  if (!next)
    return [0, carry];
  let unit = next.unitsPerCell, kept = droppingReversedCarry(carry, next.travel), total = (kept.unitsPerCell === unit ? kept.travel : kept.travel / kept.unitsPerCell * unit) + next.travel;
  if (Math.abs(total) > 16 * unit)
    return [Math.sign(total) * 16, {
      travel: 0,
      unitsPerCell: unit
    }];
  let remainder = total % unit;
  return [Math.round((total - remainder) / unit) || 0, {
    travel: remainder,
    unitsPerCell: unit
  }];
}
function droppingReversedCarry(carry, delta) {
  return Number.isFinite(delta) && delta !== 0 && Math.sign(delta) !== Math.sign(carry.travel) ? {
    travel: 0,
    unitsPerCell: carry.unitsPerCell
  } : carry;
}

// dist/src/BrowserEditingClipboard.js
var timeoutMilliseconds = 8000, BrowserEditingClipboard = class {
  reply;
  clipboard;
  lastID;
  expire;
  timer;
  actionDeadline = 0;
  hidden = !1;
  consumed;
  constructor(reply, clipboard2) {
    this.reply = reply, this.clipboard = clipboard2;
  }
  setVisible(visible) {
    if (this.hidden = !visible, !visible)
      this.actionDeadline = 0, this.expire?.();
  }
  reset() {
    clearTimeout(this.timer), this.expire = void 0, this.lastID = void 0, this.actionDeadline = 0, this.consumed = void 0;
  }
  beginAction(event) {
    if (event.isTrusted && !this.hidden)
      this.actionDeadline = performance.now() + 1500;
  }
  consume(gesture) {
    let token = { gesture };
    this.consumed = token, setTimeout(() => {
      if (this.consumed === token)
        this.consumed = void 0;
    }, 0);
  }
  consumedEvent(operation) {
    let gesture = this.consumed?.gesture;
    return (typeof gesture === "object" ? gesture.operation : gesture) === operation;
  }
  capturePaste(event) {
    let gesture = this.consumed?.gesture;
    if (event.isTrusted && typeof gesture === "object" && gesture.text === void 0) {
      let text = event.clipboardData?.getData("text/plain");
      gesture.text = editingTextFits(text) ? text : null;
    }
    return this.consumedEvent("paste");
  }
  present(frame, gesture) {
    let request = frame.clipboard;
    if (request?.id === this.lastID)
      return;
    if (clearTimeout(this.timer), this.lastID = request?.id, this.expire = void 0, !request)
      return;
    let requestID = request.id, operation = request.operation === "read" ? "paste" : request.operation, action = gesture === "command" || performance.now() < this.actionDeadline;
    if (this.actionDeadline = 0, this.hidden || operation !== (typeof gesture === "object" ? gesture.operation : gesture) && !(action && globalThis.navigator?.userActivation?.isActive) || frame.editor === "secureField" && request.operation !== "read") {
      this.reply({
        requestID,
        outcome: "denied"
      });
      return;
    }
    if (request.operation === "read" && typeof gesture === "object" && gesture.text !== void 0) {
      this.reply(gesture.text === null ? {
        requestID,
        outcome: "failed"
      } : {
        requestID,
        outcome: "text",
        text: gesture.text
      });
      return;
    }
    let finish = (result) => {
      if (this.expire !== expire)
        return;
      clearTimeout(this.timer), this.expire = void 0, this.reply(result);
    }, expire = () => finish({
      requestID,
      outcome: "timeout"
    });
    this.expire = expire, this.timer = setTimeout(expire, timeoutMilliseconds), this.access(request).then(finish);
  }
  async access(request) {
    let requestID = request.id;
    try {
      let api = this.clipboard();
      if (!api)
        return {
          requestID,
          outcome: "failed"
        };
      if (request.operation === "read") {
        let text = await api.readText();
        return editingTextFits(text) ? {
          requestID,
          outcome: "text",
          text
        } : {
          requestID,
          outcome: "failed"
        };
      }
      if (request.text === void 0)
        return {
          requestID,
          outcome: "failed"
        };
      return await api.writeText(request.text), {
        requestID,
        outcome: "confirmed"
      };
    } catch (error) {
      return {
        requestID,
        outcome: error instanceof Error && (error.name === "NotAllowedError" || error.name === "SecurityError") ? "denied" : "failed"
      };
    }
  }
};
function clipboardShortcut(key) {
  if (key.modifiers === 1 && key.key === "insert")
    return "paste";
  if (key.modifiers === 1 && key.key === "delete")
    return "cut";
  if (key.modifiers === 4 && key.key === "insert")
    return "copy";
  if (key.modifiers !== 4 && key.modifiers !== 8)
    return;
  switch (key.character?.toLowerCase()) {
    case "v":
      return "paste";
    case "c":
      return "copy";
    case "x":
      return "cut";
    default:
      return;
  }
}

// dist/src/BrowserEditingSession.js
var maximumPendingInputs = 256, maximumWaitMilliseconds = 1e4, BrowserEditingSession = class {
  send;
  report;
  convention;
  frame;
  epoch;
  hasPanelSurface = !1;
  sequence = 0n;
  outstanding;
  mirrorEpoch = Symbol();
  clipboard;
  queue = [];
  pendingUnits = 0;
  authority;
  projected;
  waiting;
  controls = [];
  heldPress;
  focusTimer;
  commandPending = !1;
  followingTyping = !1;
  inputTimer;
  constructor(send, report, convention = browserEditingConvention(), clipboard2 = () => globalThis.navigator?.clipboard) {
    this.send = send, this.report = report, this.convention = convention, this.clipboard = new BrowserEditingClipboard((data) => {
      this.enqueue({ input: {
        name: "clipboardResult2",
        data
      } });
    }, clipboard2);
  }
  get negotiated() {
    return this.frame !== void 0;
  }
  get canPresentPanel() {
    return this.hasPanelSurface;
  }
  get panelActive() {
    return this.frame?.panelActive === !0;
  }
  get caret() {
    return this.frame?.caret;
  }
  get editor() {
    return this.frame?.editor;
  }
  compositionEpoch(target) {
    return this.pendingFocus(target)?.compositionEpoch ?? this.mirrorEpoch;
  }
  pendingFocus(target) {
    if (!target)
      return;
    for (let index = this.controls.length - 1;index >= 0; index--) {
      let focus = this.controls[index]?.focus;
      if (focus?.target === target)
        return focus;
    }
    if (this.waiting?.target === target)
      return this.waiting;
  }
  matches(target) {
    return target !== void 0 && this.frame?.target === target && !this.pendingFocus(target);
  }
  projectedMirror(target) {
    return this.pendingFocus(target)?.projected ?? (this.frame?.target === target ? this.projected : void 0);
  }
  preservesNativeValue(target) {
    return !!target && (this.frame?.target === target && !!this.outstanding || this.waiting?.target === target && !!this.waiting.edits.length || this.controls.some(({ focus }) => focus?.target === target && !!focus.edits.length));
  }
  controlAction(node, action, requestID, send) {
    let target = node.actionTarget;
    if (!this.frame || !target || !this.waiting && !this.outstanding && !this.controls.length && (action !== "focus" || this.matches(target))) {
      send();
      return;
    }
    if (this.controls.length >= maximumPendingInputs) {
      this.report("Editing input queue full. Wait for the application to catch up.");
      return;
    }
    let role = node.role, before = action === "focus" ? this.projectedMirror(target) ?? documentMirror(node) : void 0, focus = action === "focus" ? {
      requestID,
      compositionEpoch: Symbol(),
      target,
      role,
      before,
      projected: before,
      edits: [],
      units: 0
    } : void 0, semanticFocus = action === "accessibilityFocus" || action === "accessibilityBlur";
    this.controls.push({
      target,
      role,
      focus,
      semanticFocus,
      send
    }), this.flushControls();
  }
  pointerDown(down, surface, x, y) {
    if (this.heldPress = void 0, !this.frame || !surface || !this.outstanding && !this.waiting?.edits.length && !this.controls.some((control) => ("down" in control) || control.focus?.edits.length)) {
      this.send(down);
      return;
    }
    let hit = (frame) => frame.accessibilityTree?.findLast((node) => {
      let [left, top, width2, height2] = node.rect;
      return node.actionTarget && !node.hidden && x >= left && x < left + width2 && y >= top && y < top + height2;
    }), { epoch, geometryRevision, viewportRevision, width, height } = surface, { actionTarget, role } = hit(surface) ?? {}, panel = this.panelActive, press = {
      down,
      current: (frame) => {
        let node = hit(frame);
        return epoch === frame.epoch && geometryRevision === frame.geometryRevision && viewportRevision === frame.viewportRevision && width === frame.width && height === frame.height && panel === this.panelActive && actionTarget === node?.actionTarget && role === node?.role && node?.isEnabled !== !1;
      }
    };
    if (this.heldPress = press, this.controls.length >= maximumPendingInputs) {
      this.report("Editing input queue full. Wait for the application to catch up.");
      return;
    }
    this.controls.push(press);
  }
  pointerMove(record) {
    if (this.heldPress)
      this.heldPress.drag = record;
    else
      this.send(record);
  }
  pointerEnd(record, cancelled = !1) {
    let press = this.heldPress;
    if (this.heldPress = void 0, !press)
      this.send(record);
    else if (cancelled)
      this.controls = this.controls.filter((item) => item !== press);
    else
      press.up = record;
  }
  flushControls() {
    while (!this.waiting && !this.outstanding) {
      let next = this.controls.shift();
      if (!next)
        return;
      if ("down" in next) {
        if (this.heldPress === next)
          this.heldPress = void 0;
        if (this.send(next.down), next.drag)
          this.send(next.drag);
        if (next.up)
          this.send(next.up);
        continue;
      }
      let { focus, send } = next;
      if (focus && this.frame?.target !== focus.target && (this.frame?.editor || focus.role === "textEditor" || focus.role === "textField" || focus.role === "secureField")) {
        this.waiting = focus, this.focusTimer = setTimeout(() => {
          this.clearControls(), this.report("Editing focus timed out. The next frame will restore the current text.");
        }, maximumWaitMilliseconds), send();
        return;
      }
      if (send(), focus)
        this.acceptFocus(focus);
    }
  }
  acceptFocus(focus) {
    let frame = this.frame;
    if (frame?.target !== focus.target || frame.editor !== focus.role || frame.panelActive || !sameMirror(focus.before, this.authority) || !frame.editable && focus.edits.some((edit) => edit.phase !== "selection"))
      return;
    this.mirrorEpoch = focus.compositionEpoch;
    for (let edit of focus.edits)
      this.queueEdit(edit);
  }
  clearControls() {
    clearTimeout(this.focusTimer), this.waiting = void 0, this.controls = [];
  }
  setVisible(visible) {
    if (!visible) {
      if (this.outstanding)
        this.outstanding.gesture = void 0;
      for (let pending of this.queue)
        pending.gesture = void 0;
    }
    this.clipboard.setVisible(visible);
  }
  reset() {
    this.clearPending(), this.frame = void 0, this.epoch = void 0, this.hasPanelSurface = !1, this.sequence = 0n, this.authority = void 0, this.projected = void 0, this.clearControls(), this.clipboard.reset(), this.mirrorEpoch = Symbol();
  }
  clearPending() {
    this.queue = [], this.outstanding = void 0, this.pendingUnits = 0, this.commandPending = !1, this.followingTyping = !1, this.projected = this.authority, clearTimeout(this.inputTimer);
  }
  present(surface) {
    let frame = surface.editingInputV2;
    if (!frame) {
      if (this.frame)
        this.reset();
      return;
    }
    if (this.frame && this.epoch !== surface.epoch)
      this.reset();
    this.epoch = surface.epoch;
    let node = frame.editor ? surface.accessibilityTree?.find((item) => item.actionTarget === frame.target && item.role === frame.editor) : void 0;
    this.hasPanelSurface = !!node && node.role !== "secureField" && node.isFocused !== !1;
    let previous = this.frame, changed = previous?.target !== frame.target || frame.generation !== previous?.generation || frame.editor !== previous?.editor || frame.panelActive !== previous?.panelActive, panelDismissed = previous?.target === frame.target && previous.editor === frame.editor && previous.panelActive && !frame.panelActive, grant = (!changed || panelDismissed) && frame.accepted && this.outstanding?.sequence === frame.acknowledged ? this.outstanding.gesture : void 0;
    if (this.frame = frame, this.authority = documentMirror(node), previous?.clipboard && previous.clipboard.id !== frame.clipboard?.id)
      this.queue = this.queue.filter(({ input }) => input.name !== "clipboardResult2");
    let ack = BigInt(frame.acknowledged);
    if (ack > this.sequence)
      this.sequence = ack;
    if (changed) {
      if (this.clearPending(), !panelDismissed)
        this.clipboard.reset();
      this.mirrorEpoch = Symbol();
    } else if (this.outstanding && ack >= BigInt(this.outstanding.sequence)) {
      let { sequence, expected, typing } = this.outstanding, diverged = expected && !sameMirror(expected, this.authority);
      if (clearTimeout(this.inputTimer), this.outstanding = void 0, frame.acknowledged !== sequence || !frame.accepted || diverged && !(typing && frame.typingTransformed && this.followTyping(node)))
        this.clearPending(), this.mirrorEpoch = Symbol();
      else {
        if (diverged || !expected && previous?.revision !== frame.revision)
          this.mirrorEpoch = Symbol();
        if (this.queue.length === 0)
          this.clearPending();
      }
    } else if (previous?.revision !== frame.revision)
      this.mirrorEpoch = Symbol(), this.clearPending();
    else if (!this.outstanding)
      this.projected = this.authority;
    if (this.clipboard.present(frame, grant), this.flush(), this.waiting || this.controls.length) {
      let available = (control) => surface.accessibilityTree?.some((item) => item.actionTarget === control.target && item.role === control.role && !item.hidden && (control.semanticFocus || item.isEnabled !== !1));
      this.controls = this.controls.filter((control) => ("down" in control) ? control.current(surface) : available(control));
      let waiting = this.waiting, reply = surface.accessibilityActionResponse, answered = waiting && reply?.requestID === waiting.requestID && reply.target === waiting.target;
      if (waiting && (changed || answered || !available(waiting))) {
        if (this.waiting = void 0, clearTimeout(this.focusTimer), available(waiting) && (!answered || reply?.result === "accepted"))
          this.acceptFocus(waiting);
      }
      this.flushControls();
    }
  }
  followTyping(node) {
    let selection = node?.textSelection;
    if (!selection || node.value?.type !== "text" || node.role === "secureField" || node.hidden || node.isEnabled === !1 || !this.frame?.editable || this.panelActive || selection[0] !== selection[1] || !Number.isInteger(selection[1]) || selection[1] < 0 || selection[1] > node.value.value.length)
      return !1;
    for (let [index, pending] of this.queue.entries()) {
      let { input } = pending;
      if (input.name !== "textEdit2" || !("replacement" in input.data))
        continue;
      let edit = input.data;
      if (edit.phase !== "insert" || !pending.useCurrentSelection && edit.start !== edit.end || !isEditingCharacter(edit.replacement)) {
        for (let removed of this.queue.splice(index))
          this.pendingUnits -= removed.units;
        break;
      }
      pending.useCurrentSelection = !0;
    }
    return this.commandPending = !0, this.followingTyping = !0, !0;
  }
  enqueue(pending) {
    let units = typeof pending.gesture === "object" ? EDITING_TEXT_BYTES : ("replacement" in pending.input.data) ? pending.input.data.replacement.length : 0;
    if (this.queue.length >= maximumPendingInputs && pending.input.name !== "clipboardResult2" || this.pendingUnits + units > 4194304)
      return this.report("Editing input queue full. Wait for the application to catch up."), !1;
    this.pendingUnits += units;
    let item = {
      ...pending,
      units
    };
    if (pending.input.name === "clipboardResult2" && !this.outstanding)
      this.queue.unshift(item);
    else
      this.queue.push(item);
    if (!("replacement" in pending.input.data) || pending.input.data.dropX !== void 0)
      this.commandPending = !0;
    return this.flush(), !0;
  }
  flush() {
    let frame = this.frame;
    if (!frame || this.outstanding)
      return;
    let pending = this.queue.shift();
    if (!pending)
      return;
    if (this.pendingUnits -= pending.units, pending.rangeEpoch && pending.rangeEpoch !== this.mirrorEpoch && !pending.useCurrentSelection) {
      this.clearPending();
      return;
    }
    let input = pending.input, expected;
    if (input.name === "textEdit2" && "replacement" in input.data) {
      let edit = input.data;
      if (pending.useCurrentSelection && edit.phase !== "selection")
        input = {
          name: "textEdit2",
          data: replacingSelection(this.authority, edit.replacement, edit.phase)
        };
      if (!this.panelActive && this.authority && "replacement" in input.data && input.data.dropX === void 0)
        expected = applyingEdit(this.authority, input.data);
    }
    let sequence = String(++this.sequence), bytes = encodeBrowserInput(frame, sequence, input);
    if (!bytes) {
      this.clearPending(), this.report("The edit exceeds the browser input limit.");
      return;
    }
    this.outstanding = {
      sequence,
      expected,
      gesture: pending.gesture,
      typing: input.name === "textEdit2" && "replacement" in input.data && input.data.phase === "insert"
    }, this.inputTimer = setTimeout(() => {
      this.clearPending(), this.clearControls(), this.report("Editing timed out. The next frame will restore the current text.");
    }, maximumWaitMilliseconds), this.send(bytes);
  }
  key(event, target, canvas = !1) {
    let frame = this.frame;
    if (!frame || target !== void 0 && !this.matches(target))
      return !1;
    let key = browserKey(event, this.convention);
    if (!key)
      return !1;
    let binding = capturedShortcut(frame.capture, key), captured = binding !== void 0 || this.panelActive && key.modifiers <= 1 && (key.key === "character" || key.key === "space");
    if (!captured && (!canvas || key.modifiers > 1 || key.key === "tab"))
      return !1;
    let shortcut = binding && clipboardShortcut(binding), gesture = shortcut === "paste" && event.isTrusted && frame.editor && !this.panelActive ? { operation: "paste" } : shortcut;
    if (captured) {
      if (typeof gesture !== "object")
        event.preventDefault();
      event.stopPropagation();
    }
    if (gesture)
      this.clipboard.consume(gesture);
    return this.enqueue({
      input: {
        name: "key2",
        data: key
      },
      gesture: gesture ?? (captured && event.isTrusted ? "command" : void 0)
    }), !0;
  }
  command(command, target = this.frame?.target) {
    if (!this.matches(target) || !this.frame?.editor)
      return !1;
    if (command === "menu" && !this.canPresentPanel)
      return !1;
    let gesture = command === "copy" || command === "cut" || command === "paste" ? command : void 0;
    if (gesture)
      this.clipboard.consume(gesture);
    return this.enqueue({
      input: {
        name: "textEdit2",
        data: { command }
      },
      gesture
    });
  }
  beforeInput(target, event) {
    if (!this.matches(target) || event.defaultPrevented || event.isComposing)
      return !1;
    if (this.panelActive)
      return this.panelInput(target, event);
    if (event.inputType === "historyUndo" || event.inputType === "historyRedo")
      return this.command(event.inputType === "historyUndo" ? "undo" : "redo");
    if (!event.cancelable || !this.frame?.editable)
      return !1;
    if (event.inputType === "insertText" && event.data && (this.commandPending || this.editor === "secureField"))
      return this.insert(target, event.data, isEditingCharacter(event.data) ? "insert" : "commit");
    return this.inputKey(event.inputType);
  }
  panelInput(target, event) {
    if (!this.panelActive || !this.matches(target))
      return !1;
    if (event.data && event.inputType.startsWith("insert")) {
      let phase = event.inputType === "insertText" && isEditingCharacter(event.data) ? "insert" : event.inputType.startsWith("insertFromPaste") || event.inputType === "insertFromDrop" ? "paste" : "commit";
      this.panelText(target, event.data, phase);
    } else
      this.inputKey(event.inputType);
    return !0;
  }
  inputKey(inputType) {
    let key = {
      insertParagraph: "return",
      insertLineBreak: "return",
      deleteContentBackward: "backspace",
      deleteContentForward: "delete"
    }[inputType];
    if (!key || !this.frame)
      return !1;
    let data = {
      key,
      modifiers: 0,
      phase: "press"
    };
    if (!capturedShortcut(this.frame.capture, data))
      return !1;
    return this.enqueue({ input: {
      name: "key2",
      data
    } });
  }
  panelText(target, text, phase) {
    if (!this.panelActive || !this.matches(target) || !text || !editingTextFits(text))
      return;
    this.enqueue({ input: {
      name: "textEdit2",
      data: replacingSelection(void 0, text, phase)
    } });
  }
  queueEdit(edit, useCurrentSelection = !1) {
    if (!editingTextFits(edit.replacement))
      return this.report("The inserted text is invalid or exceeds the browser input limit."), !1;
    let before = this.projected;
    if (before && !useCurrentSelection && edit.dropX === void 0)
      this.projected = applyingEdit(before, edit);
    let accepted = this.enqueue({
      input: {
        name: "textEdit2",
        data: edit
      },
      rangeEpoch: this.commandPending && before ? this.mirrorEpoch : void 0,
      useCurrentSelection: useCurrentSelection || this.commandPending && edit.phase === "insert"
    });
    if (!accepted)
      this.projected = before;
    return accepted;
  }
  deferUntilFocus(waiting, edit) {
    let units = this.pendingUnits + (this.waiting?.units ?? 0), count = this.queue.length + (this.waiting?.edits.length ?? 0);
    for (let { focus } of this.controls)
      units += focus?.units ?? 0, count += focus?.edits.length ?? 0;
    if (count >= maximumPendingInputs || units + edit.replacement.length > 4194304 || !editingTextFits(edit.replacement)) {
      this.report("The pending focus edit exceeds the browser input limit.");
      return;
    }
    if (waiting.edits.push(edit), waiting.units += edit.replacement.length, waiting.projected && edit.dropX === void 0)
      waiting.projected = applyingEdit(waiting.projected, edit);
  }
  drop(target, text, x, y) {
    let waiting = this.pendingFocus(target);
    if ((waiting?.role ?? this.editor) === "secureField" || this.panelActive || !text || !waiting && (!this.matches(target) || !this.frame?.editable))
      return;
    if (!editingTextFits(text)) {
      this.report("Dropped text is invalid or exceeds the browser input limit.");
      return;
    }
    let edit = {
      phase: "paste",
      replacement: text,
      start: 0,
      end: 0,
      anchor: 0,
      head: 0,
      dropX: Math.floor(x),
      dropY: Math.floor(y)
    };
    if (waiting)
      this.deferUntilFocus(waiting, edit);
    else
      this.queueEdit(edit);
  }
  paste(text) {
    if (!this.frame?.editor)
      return;
    if (this.panelActive)
      this.panelText(this.frame.target, text, "paste");
    else
      this.insert(this.frame.target, text, "paste");
  }
  insert(target, text, phase) {
    let waiting = this.pendingFocus(target);
    if (waiting && phase === "commit" && text)
      return this.deferUntilFocus(waiting, replacingSelection(waiting.projected, text, phase)), !0;
    if (!text || !this.matches(target) || !this.frame?.editable)
      return !1;
    if (phase === "paste") {
      if (text = this.editor === "textEditor" ? text.replace(/\r\n?/g, `
`) : text.replace(/[\r\n\v\f\u0085\u2028\u2029]/g, ""), !text)
        return !1;
    }
    return this.queueEdit(replacingSelection(this.projected, text, phase), this.commandPending);
  }
  nativeEdit(target, selection, phase) {
    let waiting = this.pendingFocus(target);
    if (!waiting && !this.matches(target))
      return;
    if (!waiting && phase !== "selection" && !this.frame?.editable)
      return;
    let previous = waiting ? waiting.projected : this.projected, secure = (waiting ? waiting.role : this.editor) === "secureField", edit = previous ? phase === "selection" ? selectionEdit(previous, selection) : committedEdit(previous, selection, phase) : secure && phase !== "selection" && selection.text ? replacingSelection(void 0, selection.text, phase) : void 0;
    if (!edit)
      return;
    if (!waiting && this.followingTyping && edit.phase !== "insert")
      return;
    if (waiting)
      this.deferUntilFocus(waiting, edit);
    else {
      let atSelection = this.commandPending && !!previous && !!edit.replacement && edit.start === Math.min(previous.anchor, previous.head) && edit.end === Math.max(previous.anchor, previous.head) && edit.anchor === edit.head && edit.head === edit.start + edit.replacement.length;
      this.queueEdit(edit, atSelection);
    }
  }
};

// dist/src/CanvasFocusIndicator.js
var CanvasFocusIndicator = class {
  terminal;
  element = document.createElement("div");
  ring = document.createElement("div");
  caret = document.createElement("div");
  hasFocus = !1;
  touch = !1;
  handles = [];
  setTouchInput(active) {
    if (this.touch === active)
      return;
    this.touch = active, this.refresh();
  }
  touchHandleOffset(location, cellWidth, cellHeight) {
    if (!this.touch || this.element.hidden)
      return;
    let closest = 22, result;
    for (let { position, center } of this.handles) {
      let distance = Math.hypot((center.x - location.x) * cellWidth, (center.y - location.y) * cellHeight);
      if (distance < closest)
        closest = distance, result = {
          x: position.x - location.x,
          y: position.y - location.y
        };
    }
    return result;
  }
  presentation;
  constructor(terminal) {
    this.terminal = terminal, this.element.className = "webhost-scene__focus-layer", this.element.setAttribute("aria-hidden", "true"), Object.assign(this.element.style, {
      position: "absolute",
      pointerEvents: "none",
      userSelect: "none",
      zIndex: "3",
      boxSizing: "border-box",
      margin: "0",
      padding: "0",
      border: "0"
    }), this.ring.className = "webhost-scene__focus-ring", this.caret.className = "webhost-scene__caret";
    for (let item of [this.ring, this.caret])
      Object.assign(item.style, {
        position: "absolute",
        boxSizing: "border-box",
        margin: "0",
        padding: "0",
        border: "0",
        minWidth: "0",
        maxWidth: "none",
        minHeight: "0",
        maxHeight: "none",
        pointerEvents: "none"
      });
    this.element.append(this.ring, this.caret), this.element.hidden = !0, terminal.appendChild(this.element), terminal.addEventListener("focusin", this.refresh), terminal.addEventListener("focusout", this.refresh);
  }
  refresh = () => {
    if (this.presentation)
      this.paintFocus();
    this.element.hidden = !this.hasFocus || !this.terminal.contains?.(document.activeElement), this.element.style.display = this.element.hidden ? "none" : "block";
  };
  present(frame, metrics, offsetX = 0, offsetY = 0) {
    this.presentation = {
      frame,
      metrics,
      offsetX,
      offsetY
    }, this.refresh();
  }
  paintFocus() {
    let { frame, metrics, offsetX, offsetY } = this.presentation, active = document.activeElement?.closest("[data-accessibility-id]"), activeID = active && this.terminal.contains(active) ? active.dataset.accessibilityId : void 0, focused = frame?.accessibilityTree?.find((node) => !node.hidden && (activeID ? node.id === activeID : node.isFocused));
    this.hasFocus = focused !== void 0;
    for (let handle of this.handles)
      handle.label.remove();
    if (this.handles.length = 0, this.element.style.left = `${offsetX}px`, this.element.style.top = `${offsetY}px`, this.element.style.width = `${metrics.columns * metrics.cellWidth}px`, this.element.style.height = `${metrics.rows * metrics.cellHeight}px`, this.element.style.overflow = "hidden", focused) {
      let [x, y, width, height] = focused.rect, forced = globalThis.matchMedia?.("(forced-colors: active)").matches, color = forced ? "CanvasText" : focusColor(metrics.style.theme.background), companionColor = forced ? "Canvas" : color === "#000000" ? "#ffffff" : "#000000";
      Object.assign(this.ring.style, {
        left: `${x * metrics.cellWidth}px`,
        top: `${y * metrics.cellHeight}px`,
        width: `${Math.max(1, width) * metrics.cellWidth}px`,
        height: `${Math.max(1, height) * metrics.cellHeight}px`,
        outline: `2px solid ${color}`,
        outlineOffset: "-2px",
        boxShadow: `inset 0 0 0 4px ${companionColor}`,
        forcedColorAdjust: "none"
      });
      let editing = frame?.editingInputV2, selection = focused.textSelection;
      if (this.touch && editing && !editing.panelActive && editing.editor !== "secureField" && editing.target === focused.actionTarget && selection && selection[0] !== selection[1]) {
        let backward = selection[1] < selection[0];
        for (let [bounds, above] of [[editing.anchorBounds, !backward], [editing.caret, backward]]) {
          if (!bounds)
            continue;
          let [x2, y2] = bounds, ball = document.createElement("span"), px = Math.max(7, Math.min(metrics.columns * metrics.cellWidth - 7, x2 * metrics.cellWidth)), py = Math.max(7, Math.min(metrics.rows * metrics.cellHeight - 7, above ? y2 * metrics.cellHeight - 4 : (y2 + 1) * metrics.cellHeight + 4));
          ball.className = "webhost-scene__selection-handle", Object.assign(ball.style, {
            position: "absolute",
            pointerEvents: "none",
            boxSizing: "border-box",
            left: `${px - 7}px`,
            top: `${py - 7}px`,
            width: "14px",
            height: "14px",
            background: forced ? "Highlight" : "#2078e6",
            border: `2px solid ${color}`,
            borderRadius: "50%",
            boxShadow: `0 0 0 1px ${companionColor}`,
            forcedColorAdjust: "none"
          }), this.element.appendChild(ball), this.handles.push({
            label: ball,
            center: {
              x: px / metrics.cellWidth,
              y: py / metrics.cellHeight
            },
            position: {
              x: x2 + 0.01,
              y: y2 + 0.5
            }
          });
        }
      }
      let anchor = focused.cursorAnchor;
      if (this.caret.hidden = !anchor || !focused.isFocused || focused.isEnabled === !1 || ![
        "textField",
        "textEditor",
        "secureField"
      ].includes(focused.role), this.caret.style.display = this.caret.hidden ? "none" : "block", anchor)
        Object.assign(this.caret.style, {
          left: `${anchor[0] * metrics.cellWidth}px`,
          top: `${anchor[1] * metrics.cellHeight}px`,
          width: "2px",
          height: `${metrics.cellHeight}px`,
          background: color,
          boxShadow: `1px 0 0 ${companionColor}`,
          forcedColorAdjust: "none"
        });
    }
  }
  dispose() {
    this.terminal.removeEventListener("focusin", this.refresh), this.terminal.removeEventListener("focusout", this.refresh), this.hasFocus = !1, this.presentation = void 0, this.element.remove();
  }
};
function focusColor(background) {
  let hex = background.match(/^#([\da-f]{6})/i)?.[1];
  if (!hex)
    return "#ffffff";
  let channels = [
    0,
    2,
    4
  ].map((offset2) => parseInt(hex.slice(offset2, offset2 + 2), 16) / 255).map((value) => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4), luminance = channels[0] * 0.2126 + channels[1] * 0.7152 + channels[2] * 0.0722;
  return (luminance + 0.05) / 0.05 >= 1.05 / (luminance + 0.05) ? "#000000" : "#ffffff";
}

// dist/src/SurfaceTypography.js
function fontForStyle(terminalStyle, style) {
  let emphasis = style?.em ?? 0;
  return `${(emphasis & 2) !== 0 ? "italic " : ""}${(emphasis & 1) !== 0 ? "700 " : ""}${terminalStyle.fontSize}px ${terminalStyle.fontFamily}`;
}

// dist/src/CanvasCellMetrics.js
var CanvasCellProbe = class {
  mount;
  element;
  faces;
  styleKey;
  canvas;
  constructor(mount) {
    this.mount = mount;
    let doc = mount.ownerDocument ?? document;
    this.canvas = mount.querySelector?.("canvas.webhost-scene__surface") ?? void 0, this.element = doc.createElement("div"), this.element.setAttribute("aria-hidden", "true"), Object.assign(this.element.style, {
      position: "absolute",
      visibility: "hidden",
      pointerEvents: "none",
      userSelect: "none",
      width: "max-content",
      height: "auto",
      left: "0",
      top: "0",
      overflow: "hidden",
      contain: "layout style",
      margin: "0",
      padding: "0",
      border: "0"
    }), this.faces = [
      0,
      1,
      2,
      3
    ].map(() => {
      let line = doc.createElement("div"), text = doc.createElement("span"), baseline = doc.createElement("span");
      return Object.assign(baseline.style, {
        display: "inline-block",
        width: "0",
        height: "0",
        padding: "0",
        margin: "0",
        border: "0",
        verticalAlign: "baseline"
      }), line.append(text, baseline), this.element.appendChild(line), {
        line,
        text,
        baseline
      };
    }), mount.appendChild(this.element);
  }
  configure(style) {
    let key = fontForStyle(style);
    if (key === this.styleKey)
      return;
    this.styleKey = key, this.faces.forEach(({ line, text }, em) => {
      Object.assign(line.style, {
        display: "block",
        width: "max-content",
        height: "auto",
        padding: "0",
        margin: "0",
        border: "0",
        font: fontForStyle(style, { em }),
        lineHeight: "1.35",
        whiteSpace: "pre"
      }), Object.assign(text.style, {
        display: "inline",
        font: "inherit",
        lineHeight: "1.35",
        padding: "0",
        margin: "0",
        border: "0",
        fontVariantLigatures: "none",
        fontKerning: "none",
        fontSynthesis: "none",
        letterSpacing: "0px",
        wordSpacing: "0px",
        whiteSpace: "pre",
        direction: "ltr",
        unicodeBidi: "isolate"
      }), text.textContent = "W".repeat(64);
    });
  }
  measure(style, scaleX, scaleY) {
    let canvasCSS = this.canvas && this.mount.ownerDocument?.defaultView?.getComputedStyle(this.canvas);
    if (canvasCSS)
      style = {
        ...style,
        fontSize: Number.parseFloat(canvasCSS.fontSize) || style.fontSize,
        fontFamily: canvasCSS.fontFamily || style.fontFamily
      };
    this.configure(style);
    let spacing = {};
    if (canvasCSS)
      for (let key of [
        "letterSpacing",
        "wordSpacing",
        "lineHeight"
      ]) {
        let value = Number.parseFloat(canvasCSS[key]);
        if (Number.isFinite(value) && value > 0)
          spacing[key] = value;
      }
    for (let { line, text } of this.faces)
      line.style.lineHeight = text.style.lineHeight = spacing.lineHeight === void 0 ? "1.35" : `${spacing.lineHeight}px`, text.style.letterSpacing = `${spacing.letterSpacing ?? 0}px`, text.style.wordSpacing = `${spacing.wordSpacing ?? 0}px`;
    let width = 0, height = 0, baseline = 0;
    for (let face2 of this.faces) {
      let rect2 = face2.text.getBoundingClientRect(), line = face2.line.getBoundingClientRect();
      if (!(rect2.width > 0 && line.height > 0))
        return;
      width = Math.max(width, rect2.width / scaleX / 64), height = Math.max(height, line.height / scaleY), baseline = Math.max(baseline, (face2.baseline.getBoundingClientRect().top - line.top) / scaleY);
    }
    let baseAdvance = width, face = this.faces[0];
    for (let [sample, span] of [
      [" ", 1],
      ["é", 1],
      ["漢", 2],
      ["\uD83D\uDE42", 2],
      ["\uD83D\uDC69‍\uD83D\uDCBB", 2]
    ]) {
      face.text.textContent = sample;
      let rect2 = face.text.getBoundingClientRect();
      width = Math.max(width, rect2.width / scaleX / span), height = Math.max(height, face.line.getBoundingClientRect().height / scaleY);
    }
    if (face.text.textContent = "W".repeat(64), ![
      width,
      height,
      baseline
    ].every(Number.isFinite) || width <= 0 || height <= 0)
      return;
    let computed = this.mount.ownerDocument?.defaultView?.getComputedStyle(face.text);
    return {
      width: Math.ceil(width - 0.03125),
      height: Math.ceil(height - 0.03125),
      advance: baseAdvance,
      baseline,
      fontSize: Number.parseFloat(computed?.fontSize ?? "") || style.fontSize,
      fontFamily: computed?.fontFamily || style.fontFamily,
      spacingKey: JSON.stringify(spacing)
    };
  }
  dispose() {
    this.element.remove();
  }
};

// dist/src/CanvasGeometry.js
function makeCanvasGeometry(revision, fontIdentity, cells, content) {
  let numbers = [
    revision,
    cells.width,
    cells.height,
    cells.baseline,
    cells.fontSize,
    ...Object.values(content)
  ];
  if (!Number.isSafeInteger(revision) || revision < 1 || !numbers.every(Number.isFinite) || content.width <= 0 || content.height <= 0 || cells.width <= 0 || cells.height <= 0 || content.scaleX <= 0 || content.scaleY <= 0)
    return;
  let cellWidth = Math.ceil(cells.width), cellHeight = Math.ceil(cells.height), requestedColumns = Math.floor(content.width / cellWidth), requestedRows = Math.floor(content.height / cellHeight);
  if (requestedColumns < 1 || requestedRows < 1)
    return;
  let columns = Math.min(HOST_WIRE_MAX_GRID_DIMENSION, requestedColumns), rows = Math.min(HOST_WIRE_MAX_GRID_DIMENSION, requestedRows, Math.floor(HOST_WIRE_MAX_GRID_CELLS / columns));
  return Object.freeze({
    revision,
    fontIdentity,
    fontSize: cells.fontSize,
    cellWidth,
    cellHeight,
    baseline: cells.baseline,
    columns,
    rows,
    content: Object.freeze({ ...content }),
    bounded: columns !== requestedColumns || rows !== requestedRows
  });
}
function validateTransforms(mount) {
  let view = mount.ownerDocument?.defaultView;
  if (!view)
    return;
  for (let node = mount;node; node = node.parentElement) {
    let css = view.getComputedStyle(node);
    if (css.perspective !== "none" || css.rotate && css.rotate !== "none" && css.rotate !== "0deg")
      throw Error("Canvas host supports positive axis-aligned scale and translation; rotation, skew and perspective require a different embedding.");
    if (css.scale && css.scale !== "none" && css.scale.split(/\s+/).some((v) => Number(v) <= 0))
      throw Error("Canvas host requires a positive embedding scale.");
    if (css.transform !== "none") {
      let matrix = new DOMMatrixReadOnly(css.transform);
      if (!matrix.is2D || Math.abs(matrix.b) > 0.00000001 || Math.abs(matrix.c) > 0.00000001 || matrix.a <= 0 || matrix.d <= 0)
        throw Error("Canvas host supports positive axis-aligned scale and translation; rotation, skew and perspective require a different embedding.");
    }
  }
}
function measureCanvasContentBox(mount) {
  let rect2 = mount.getBoundingClientRect();
  if (!(rect2.width > 0 && rect2.height > 0))
    return;
  validateTransforms(mount);
  let css = mount.ownerDocument?.defaultView?.getComputedStyle(mount), number = (value) => Number.parseFloat(value ?? "") || 0, pl = number(css?.paddingLeft), pr = number(css?.paddingRight), pt = number(css?.paddingTop), pb = number(css?.paddingBottom), bl = number(css?.borderLeftWidth), br = number(css?.borderRightWidth), bt = number(css?.borderTopWidth), bb = number(css?.borderBottomWidth), borderBox = css?.boxSizing === "border-box", width = css ? number(css.width) - (borderBox ? pl + pr + bl + br : 0) : rect2.width, height = css ? number(css.height) - (borderBox ? pt + pb + bt + bb : 0) : rect2.height, scaleX = rect2.width / (width + pl + pr + bl + br), scaleY = rect2.height / (height + pt + pb + bt + bb);
  if (!(width > 0 && height > 0 && scaleX > 0 && scaleY > 0))
    return;
  return {
    width,
    height,
    scaleX,
    scaleY,
    left: rect2.left + (bl + pl) * scaleX,
    top: rect2.top + (bt + pt) * scaleY,
    offsetX: pl,
    offsetY: pt
  };
}
var CanvasGeometryController = class {
  mount;
  probe;
  pending;
  presented;
  typography;
  constructor(mount) {
    this.mount = mount, this.probe = new CanvasCellProbe(mount);
  }
  measure(style) {
    let content = measureCanvasContentBox(this.mount);
    if (!content)
      return;
    let cells = this.probe.measure(style, content.scaleX, content.scaleY);
    if (!cells)
      return;
    let prior = this.typography;
    if (prior?.identity === (cells.fontFamily ?? style.fontFamily) && prior.cells.fontSize === cells.fontSize && prior.cells.spacingKey === cells.spacingKey && Math.abs(prior.cells.advance - cells.advance) <= 0.03125 && prior.cells.height === cells.height)
      cells = prior.cells;
    else
      this.typography = {
        identity: cells.fontFamily ?? style.fontFamily,
        cells
      };
    let previous = this.pending, next = makeCanvasGeometry(previous?.revision ?? 1, cells.fontFamily ?? style.fontFamily, cells, content);
    if (!next)
      return;
    let layoutChanged = previous && [
      "fontIdentity",
      "fontSize",
      "cellWidth",
      "cellHeight",
      "columns",
      "rows"
    ].some((key) => previous[key] !== next[key]);
    if (layoutChanged && previous.revision >= Number.MAX_SAFE_INTEGER)
      throw Error("Canvas geometry revision exhausted; remount the scene.");
    return this.pending = Object.freeze({
      ...next,
      revision: next.revision + (layoutChanged ? 1 : 0)
    }), this.pending;
  }
  present(snapshot) {
    this.presented = snapshot;
  }
  dispose() {
    this.probe.dispose(), this.pending = void 0, this.presented = void 0;
  }
};

// dist/src/RasterAllocationBudget.js
function boundedCanvasSize(cssWidth, cssHeight, scale) {
  if (![
    cssWidth,
    cssHeight,
    scale
  ].every((value) => Number.isFinite(value) && value > 0))
    return {
      width: 1,
      height: 1,
      scale: 1
    };
  let requestedWidth = Math.ceil(cssWidth * scale), requestedHeight = Math.ceil(cssHeight * scale);
  if (requestedWidth <= 8192 && requestedHeight <= 8192 && requestedWidth * requestedHeight <= 16777216)
    return {
      width: requestedWidth,
      height: requestedHeight,
      scale
    };
  let boundedScale = Math.min(scale, 8192 / cssWidth, 8192 / cssHeight, Math.sqrt(16777216 / cssWidth / cssHeight));
  return {
    width: Math.max(1, Math.floor(cssWidth * boundedScale)),
    height: Math.max(1, Math.floor(cssHeight * boundedScale)),
    scale: boundedScale
  };
}

// dist/src/SurfaceRenderer.js
function resolvedSurfaceForeground(style, terminalStyle) {
  if ((style?.em ?? 0) & 16)
    return style?.bg ?? terminalStyle.theme.background;
  return style?.fg ?? terminalStyle.theme.foreground;
}
function resolvedSurfaceBackground(style, terminalStyle) {
  if ((style?.em ?? 0) & 16)
    return style?.fg ?? terminalStyle.theme.foreground;
  return style?.bg;
}

// dist/src/StaticGif.js
function firstGifFrame(bytes) {
  let fail = () => {
    throw Error("Invalid GIF container");
  };
  if (bytes.length < 13 || String.fromCharCode(...bytes.subarray(0, 6)) !== "GIF89a" && String.fromCharCode(...bytes.subarray(0, 6)) !== "GIF87a")
    return fail();
  let offset2 = 13 + (bytes[10] & 128 ? 3 * 2 ** ((bytes[10] & 7) + 1) : 0);
  if (offset2 > bytes.length)
    return fail();
  let header = bytes.slice(0, offset2), control = /* @__PURE__ */ new Uint8Array(0), subBlocks = () => {
    while (offset2 < bytes.length) {
      let size = bytes[offset2++];
      if (!size)
        return;
      if (offset2 += size, offset2 > bytes.length)
        return fail();
    }
    return fail();
  };
  while (offset2 < bytes.length) {
    let start = offset2, marker = bytes[offset2++];
    if (marker === 33) {
      let label = bytes[offset2++];
      if (label === 249 && bytes[offset2] !== 4)
        return fail();
      if (subBlocks(), label === 249)
        control = bytes.slice(start, offset2);
    } else if (marker === 44) {
      if (offset2 + 9 > bytes.length)
        return fail();
      let word = (at) => bytes[at] | bytes[at + 1] << 8, width = word(offset2 + 4), height = word(offset2 + 6);
      if (!width || !height || word(offset2) + width > word(6) || word(offset2 + 2) + height > word(8))
        return fail();
      let packed = bytes[offset2 + 8];
      if (offset2 += 9 + (packed & 128 ? 3 * 2 ** ((packed & 7) + 1) : 0), offset2 >= bytes.length)
        return fail();
      if (bytes[offset2] < 2 || bytes[offset2] > 8)
        return fail();
      offset2++, subBlocks();
      let frame = bytes.subarray(start, offset2), result = new Uint8Array(header.length + control.length + frame.length + 1);
      return result.set(header), result.set(control, header.length), result.set(frame, header.length + control.length), result[result.length - 1] = 59, result;
    } else
      return fail();
  }
  return fail();
}

// dist/src/TextDecorationGeometry.js
function emitTextDecoration(sink, pattern, x, y, width) {
  if (pattern === "double") {
    sink.fillRect(x, y - 1.5, width, 1), sink.fillRect(x, y + 0.5, width, 1);
    return;
  }
  if (pattern === "curly") {
    let start = x - positiveRemainder(x, 6);
    sink.lineWidth = 1, sink.lineCap = "butt", sink.setLineDash([]), sink.beginPath(), sink.moveTo(start, y);
    for (let p2 = start;p2 < x + width; p2 += 6)
      sink.bezierCurveTo(p2 + 1, y - 2, p2 + 2, y - 2, p2 + 3, y), sink.bezierCurveTo(p2 + 4, y + 2, p2 + 5, y + 2, p2 + 6, y);
    sink.stroke();
    return;
  }
  let patternLengths = {
    solid: [width],
    dot: [1, 3],
    dash: [4, 3],
    dashDot: [
      4,
      3,
      1,
      3
    ],
    dashDotDot: [
      4,
      3,
      1,
      3,
      1,
      3
    ]
  }[pattern] ?? [width];
  if (pattern === "solid") {
    sink.fillRect(x, y - 0.5, width, 1);
    return;
  }
  let p = x - positiveRemainder(x, patternLengths.reduce((sum, value) => sum + value, 0));
  while (p < x + width)
    for (let [index, length] of patternLengths.entries()) {
      let left = Math.max(x, p), right = Math.min(x + width, p + length);
      if (index % 2 === 0 && right > left)
        sink.fillRect(left, y - 0.5, right - left, 1);
      p += length;
    }
}
function positiveRemainder(value, divisor) {
  return (value % divisor + divisor) % divisor;
}

// dist/src/GlyphGeometry.js
var lineSpecs = {
  9472: [
    0,
    1,
    0,
    1
  ],
  9473: [
    0,
    2,
    0,
    2
  ],
  9474: [
    1,
    0,
    1,
    0
  ],
  9475: [
    2,
    0,
    2,
    0
  ],
  9484: [
    0,
    1,
    1,
    0
  ],
  9485: [
    0,
    2,
    1,
    0
  ],
  9486: [
    0,
    1,
    2,
    0
  ],
  9487: [
    0,
    2,
    2,
    0
  ],
  9488: [
    0,
    0,
    1,
    1
  ],
  9489: [
    0,
    0,
    1,
    2
  ],
  9490: [
    0,
    0,
    2,
    1
  ],
  9491: [
    0,
    0,
    2,
    2
  ],
  9492: [
    1,
    1,
    0,
    0
  ],
  9493: [
    1,
    2,
    0,
    0
  ],
  9494: [
    2,
    1,
    0,
    0
  ],
  9495: [
    2,
    2,
    0,
    0
  ],
  9496: [
    1,
    0,
    0,
    1
  ],
  9497: [
    1,
    0,
    0,
    2
  ],
  9498: [
    2,
    0,
    0,
    1
  ],
  9499: [
    2,
    0,
    0,
    2
  ],
  9500: [
    1,
    1,
    1,
    0
  ],
  9501: [
    1,
    2,
    1,
    0
  ],
  9502: [
    2,
    1,
    1,
    0
  ],
  9503: [
    1,
    1,
    2,
    0
  ],
  9504: [
    2,
    1,
    2,
    0
  ],
  9505: [
    2,
    2,
    1,
    0
  ],
  9506: [
    1,
    2,
    2,
    0
  ],
  9507: [
    2,
    2,
    2,
    0
  ],
  9508: [
    1,
    0,
    1,
    1
  ],
  9509: [
    1,
    0,
    1,
    2
  ],
  9510: [
    2,
    0,
    1,
    1
  ],
  9511: [
    1,
    0,
    2,
    1
  ],
  9512: [
    2,
    0,
    2,
    1
  ],
  9513: [
    2,
    0,
    1,
    2
  ],
  9514: [
    1,
    0,
    2,
    2
  ],
  9515: [
    2,
    0,
    2,
    2
  ],
  9516: [
    0,
    1,
    1,
    1
  ],
  9517: [
    0,
    1,
    1,
    2
  ],
  9518: [
    0,
    2,
    1,
    1
  ],
  9519: [
    0,
    2,
    1,
    2
  ],
  9520: [
    0,
    1,
    2,
    1
  ],
  9521: [
    0,
    1,
    2,
    2
  ],
  9522: [
    0,
    2,
    2,
    1
  ],
  9523: [
    0,
    2,
    2,
    2
  ],
  9524: [
    1,
    1,
    0,
    1
  ],
  9525: [
    1,
    1,
    0,
    2
  ],
  9526: [
    1,
    2,
    0,
    1
  ],
  9527: [
    1,
    2,
    0,
    2
  ],
  9528: [
    2,
    1,
    0,
    1
  ],
  9529: [
    2,
    1,
    0,
    2
  ],
  9530: [
    2,
    2,
    0,
    1
  ],
  9531: [
    2,
    2,
    0,
    2
  ],
  9532: [
    1,
    1,
    1,
    1
  ],
  9533: [
    1,
    1,
    1,
    2
  ],
  9534: [
    1,
    2,
    1,
    1
  ],
  9535: [
    1,
    2,
    1,
    2
  ],
  9536: [
    2,
    1,
    1,
    1
  ],
  9537: [
    1,
    1,
    2,
    1
  ],
  9538: [
    2,
    1,
    2,
    1
  ],
  9539: [
    2,
    1,
    1,
    2
  ],
  9540: [
    2,
    2,
    1,
    1
  ],
  9541: [
    1,
    1,
    2,
    2
  ],
  9542: [
    1,
    2,
    2,
    1
  ],
  9543: [
    2,
    2,
    1,
    2
  ],
  9544: [
    1,
    2,
    2,
    2
  ],
  9545: [
    2,
    1,
    2,
    2
  ],
  9546: [
    2,
    2,
    2,
    1
  ],
  9547: [
    2,
    2,
    2,
    2
  ],
  9552: [
    0,
    3,
    0,
    3
  ],
  9553: [
    3,
    0,
    3,
    0
  ],
  9554: [
    0,
    3,
    1,
    0
  ],
  9555: [
    0,
    1,
    3,
    0
  ],
  9556: [
    0,
    3,
    3,
    0
  ],
  9557: [
    0,
    0,
    1,
    3
  ],
  9558: [
    0,
    0,
    3,
    1
  ],
  9559: [
    0,
    0,
    3,
    3
  ],
  9560: [
    1,
    3,
    0,
    0
  ],
  9561: [
    3,
    1,
    0,
    0
  ],
  9562: [
    3,
    3,
    0,
    0
  ],
  9563: [
    1,
    0,
    0,
    3
  ],
  9564: [
    3,
    0,
    0,
    1
  ],
  9565: [
    3,
    0,
    0,
    3
  ],
  9566: [
    1,
    3,
    1,
    0
  ],
  9567: [
    3,
    1,
    3,
    0
  ],
  9568: [
    3,
    3,
    3,
    0
  ],
  9569: [
    1,
    0,
    1,
    3
  ],
  9570: [
    3,
    0,
    3,
    1
  ],
  9571: [
    3,
    0,
    3,
    3
  ],
  9572: [
    0,
    3,
    1,
    3
  ],
  9573: [
    0,
    1,
    3,
    1
  ],
  9574: [
    0,
    3,
    3,
    3
  ],
  9575: [
    1,
    3,
    0,
    3
  ],
  9576: [
    3,
    1,
    0,
    1
  ],
  9577: [
    3,
    3,
    0,
    3
  ],
  9578: [
    1,
    3,
    1,
    3
  ],
  9579: [
    3,
    1,
    3,
    1
  ],
  9580: [
    3,
    3,
    3,
    3
  ],
  9588: [
    0,
    0,
    0,
    1
  ],
  9589: [
    1,
    0,
    0,
    0
  ],
  9590: [
    0,
    1,
    0,
    0
  ],
  9591: [
    0,
    0,
    1,
    0
  ],
  9592: [
    0,
    0,
    0,
    2
  ],
  9593: [
    2,
    0,
    0,
    0
  ],
  9594: [
    0,
    2,
    0,
    0
  ],
  9595: [
    0,
    0,
    2,
    0
  ],
  9596: [
    0,
    2,
    0,
    1
  ],
  9597: [
    1,
    0,
    2,
    0
  ],
  9598: [
    0,
    1,
    0,
    2
  ],
  9599: [
    2,
    0,
    1,
    0
  ]
};
function canRenderGeometricGlyph(text) {
  let codePoint = singleCodePoint(text);
  if (codePoint === void 0)
    return !1;
  return codePoint >= 9472 && codePoint <= 9631 || codePoint >= 10240 && codePoint <= 10495;
}
function emitGlyphGeometry(context, text, rect2) {
  let codePoint = singleCodePoint(text);
  if (codePoint === void 0)
    return !1;
  if (codePoint >= 9472 && codePoint <= 9599)
    return drawBoxDrawingCodePoint(context, codePoint, rect2);
  if (codePoint >= 9600 && codePoint <= 9631)
    return drawBlockElement(context, codePoint, rect2);
  if (codePoint >= 10240 && codePoint <= 10495)
    return drawBraille(context, codePoint, rect2);
  return !1;
}
function singleCodePoint(text) {
  let characters = Array.from(text);
  if (characters.length !== 1)
    return;
  return characters[0]?.codePointAt(0);
}
function drawBoxDrawingCodePoint(context, codePoint, rect2) {
  let spec = lineSpecs[codePoint];
  if (spec)
    return drawCellLines(context, spec, rect2), !0;
  switch (codePoint) {
    case 9476:
      return drawDashedHorizontal(context, rect2, 1, 3), !0;
    case 9477:
      return drawDashedHorizontal(context, rect2, 2, 3), !0;
    case 9478:
      return drawDashedVertical(context, rect2, 1, 3), !0;
    case 9479:
      return drawDashedVertical(context, rect2, 2, 3), !0;
    case 9480:
      return drawDashedHorizontal(context, rect2, 1, 4), !0;
    case 9481:
      return drawDashedHorizontal(context, rect2, 2, 4), !0;
    case 9482:
      return drawDashedVertical(context, rect2, 1, 4), !0;
    case 9483:
      return drawDashedVertical(context, rect2, 2, 4), !0;
    case 9548:
      return drawDashedHorizontal(context, rect2, 1, 2), !0;
    case 9549:
      return drawDashedHorizontal(context, rect2, 2, 2), !0;
    case 9550:
      return drawDashedVertical(context, rect2, 1, 2), !0;
    case 9551:
      return drawDashedVertical(context, rect2, 2, 2), !0;
    case 9585:
      return drawDiagonal(context, rect2, !1), !0;
    case 9586:
      return drawDiagonal(context, rect2, !0), !0;
    case 9587:
      return drawDiagonal(context, rect2, !1), drawDiagonal(context, rect2, !0), !0;
    case 9581:
      return drawArc(context, rect2, "topLeft"), !0;
    case 9582:
      return drawArc(context, rect2, "topRight"), !0;
    case 9583:
      return drawArc(context, rect2, "bottomRight"), !0;
    case 9584:
      return drawArc(context, rect2, "bottomLeft"), !0;
    default:
      return !1;
  }
}
function strokeMetrics(rect2) {
  let unit = Math.max(1, Math.round(Math.min(rect2.width, rect2.height) / 16));
  return {
    light: unit,
    heavy: unit * 2,
    doubleGap: unit
  };
}
function drawCellLines(context, spec, rect2) {
  let metrics = strokeMetrics(rect2), edges = [
    [spec[0], "north"],
    [spec[1], "east"],
    [spec[2], "south"],
    [spec[3], "west"]
  ];
  for (let [weight, direction] of edges.sort((lhs, rhs) => lhs[0] - rhs[0]))
    drawHalfStroke(context, weight, direction, rect2, metrics);
}
function drawHalfStroke(context, weight, direction, rect2, metrics) {
  if (weight === 0)
    return;
  let cx = rect2.x + rect2.width / 2, cy = rect2.y + rect2.height / 2, maxX = rect2.x + rect2.width, maxY = rect2.y + rect2.height, segment = (thickness, offset2) => {
    switch (direction) {
      case "north":
        context.fillRect(cx - thickness / 2 + offset2, rect2.y, thickness, cy - rect2.y + thickness / 2);
        break;
      case "south":
        context.fillRect(cx - thickness / 2 + offset2, cy - thickness / 2, thickness, maxY - cy + thickness / 2);
        break;
      case "west":
        context.fillRect(rect2.x, cy - thickness / 2 + offset2, cx - rect2.x + thickness / 2, thickness);
        break;
      case "east":
        context.fillRect(cx - thickness / 2, cy - thickness / 2 + offset2, maxX - cx + thickness / 2, thickness);
        break;
    }
  };
  switch (weight) {
    case 1:
      segment(metrics.light, 0);
      break;
    case 2:
      segment(metrics.heavy, 0);
      break;
    case 3: {
      let thickness = metrics.light, offset2 = (thickness + metrics.doubleGap) / 2;
      segment(thickness, -offset2), segment(thickness, offset2);
      break;
    }
  }
}
function drawDashedHorizontal(context, rect2, weight, segments) {
  let metrics = strokeMetrics(rect2), thickness = weight === 2 ? metrics.heavy : metrics.light, segmentWidth = rect2.width / segments, dashWidth = segmentWidth * 0.55, gapWidth = segmentWidth - dashWidth, cy = rect2.y + rect2.height / 2;
  for (let index = 0;index < segments; index += 1) {
    let x = rect2.x + index * segmentWidth + gapWidth / 2;
    context.fillRect(x, cy - thickness / 2, dashWidth, thickness);
  }
}
function drawDashedVertical(context, rect2, weight, segments) {
  let metrics = strokeMetrics(rect2), thickness = weight === 2 ? metrics.heavy : metrics.light, segmentHeight = rect2.height / segments, dashHeight = segmentHeight * 0.55, gapHeight = segmentHeight - dashHeight, cx = rect2.x + rect2.width / 2;
  for (let index = 0;index < segments; index += 1) {
    let y = rect2.y + index * segmentHeight + gapHeight / 2;
    context.fillRect(cx - thickness / 2, y, thickness, dashHeight);
  }
}
function drawDiagonal(context, rect2, descending) {
  if (context.lineWidth = strokeMetrics(rect2).light, context.lineCap = "square", context.setLineDash([]), context.beginPath(), descending)
    context.moveTo(rect2.x, rect2.y), context.lineTo(rect2.x + rect2.width, rect2.y + rect2.height);
  else
    context.moveTo(rect2.x + rect2.width, rect2.y), context.lineTo(rect2.x, rect2.y + rect2.height);
  context.stroke(), context.lineCap = "butt";
}
function drawArc(context, rect2, corner) {
  let metrics = strokeMetrics(rect2), cx = rect2.x + rect2.width / 2, cy = rect2.y + rect2.height / 2, maxX = rect2.x + rect2.width, maxY = rect2.y + rect2.height, radius = Math.min(rect2.width, rect2.height) * 0.4, kappa = radius * 0.5523;
  switch (context.lineWidth = metrics.light, context.lineCap = "butt", context.setLineDash([]), context.beginPath(), corner) {
    case "topLeft":
      context.moveTo(cx, cy + radius), context.lineTo(cx, maxY), context.moveTo(cx + radius, cy), context.lineTo(maxX, cy), context.moveTo(cx, cy + radius), context.bezierCurveTo(cx, cy + radius - kappa, cx + radius - kappa, cy, cx + radius, cy);
      break;
    case "topRight":
      context.moveTo(cx, cy + radius), context.lineTo(cx, maxY), context.moveTo(cx - radius, cy), context.lineTo(rect2.x, cy), context.moveTo(cx - radius, cy), context.bezierCurveTo(cx - radius + kappa, cy, cx, cy + radius - kappa, cx, cy + radius);
      break;
    case "bottomRight":
      context.moveTo(cx, cy - radius), context.lineTo(cx, rect2.y), context.moveTo(cx - radius, cy), context.lineTo(rect2.x, cy), context.moveTo(cx, cy - radius), context.bezierCurveTo(cx, cy - radius + kappa, cx - radius + kappa, cy, cx - radius, cy);
      break;
    case "bottomLeft":
      context.moveTo(cx, cy - radius), context.lineTo(cx, rect2.y), context.moveTo(cx + radius, cy), context.lineTo(maxX, cy), context.moveTo(cx + radius, cy), context.bezierCurveTo(cx + radius - kappa, cy, cx, cy - radius + kappa, cx, cy - radius);
      break;
  }
  context.stroke();
}
function drawBlockElement(context, codePoint, rect2) {
  let maxX = rect2.x + rect2.width, maxY = rect2.y + rect2.height, lowerEighths = (count) => {
    let height = rect2.height * count / 8;
    context.fillRect(rect2.x, maxY - height, rect2.width, height);
  }, leftEighths = (count) => {
    let width = rect2.width * count / 8;
    context.fillRect(rect2.x, rect2.y, width, rect2.height);
  };
  switch (codePoint) {
    case 9600:
      return context.fillRect(rect2.x, rect2.y, rect2.width, rect2.height / 2), !0;
    case 9601:
      return lowerEighths(1), !0;
    case 9602:
      return lowerEighths(2), !0;
    case 9603:
      return lowerEighths(3), !0;
    case 9604:
      return lowerEighths(4), !0;
    case 9605:
      return lowerEighths(5), !0;
    case 9606:
      return lowerEighths(6), !0;
    case 9607:
      return lowerEighths(7), !0;
    case 9608:
      return context.fillRect(rect2.x, rect2.y, rect2.width, rect2.height), !0;
    case 9609:
      return leftEighths(7), !0;
    case 9610:
      return leftEighths(6), !0;
    case 9611:
      return leftEighths(5), !0;
    case 9612:
      return leftEighths(4), !0;
    case 9613:
      return leftEighths(3), !0;
    case 9614:
      return leftEighths(2), !0;
    case 9615:
      return leftEighths(1), !0;
    case 9616:
      return context.fillRect(rect2.x + rect2.width / 2, rect2.y, rect2.width / 2, rect2.height), !0;
    case 9617:
      return drawShade(context, rect2, "light"), !0;
    case 9618:
      return drawShade(context, rect2, "medium"), !0;
    case 9619:
      return drawShade(context, rect2, "dark"), !0;
    case 9620:
      return context.fillRect(rect2.x, rect2.y, rect2.width, rect2.height / 8), !0;
    case 9621:
      return context.fillRect(maxX - rect2.width / 8, rect2.y, rect2.width / 8, rect2.height), !0;
    case 9622:
      return fillQuadrants(context, rect2, ["bottomLeft"]), !0;
    case 9623:
      return fillQuadrants(context, rect2, ["bottomRight"]), !0;
    case 9624:
      return fillQuadrants(context, rect2, ["topLeft"]), !0;
    case 9625:
      return fillQuadrants(context, rect2, [
        "topLeft",
        "bottomLeft",
        "bottomRight"
      ]), !0;
    case 9626:
      return fillQuadrants(context, rect2, ["topLeft", "bottomRight"]), !0;
    case 9627:
      return fillQuadrants(context, rect2, [
        "topLeft",
        "topRight",
        "bottomLeft"
      ]), !0;
    case 9628:
      return fillQuadrants(context, rect2, [
        "topLeft",
        "topRight",
        "bottomRight"
      ]), !0;
    case 9629:
      return fillQuadrants(context, rect2, ["topRight"]), !0;
    case 9630:
      return fillQuadrants(context, rect2, ["topRight", "bottomLeft"]), !0;
    case 9631:
      return fillQuadrants(context, rect2, [
        "topRight",
        "bottomLeft",
        "bottomRight"
      ]), !0;
    default:
      return !1;
  }
}
function fillQuadrants(context, rect2, quadrants) {
  let halfWidth = rect2.width / 2, halfHeight = rect2.height / 2;
  for (let quadrant of quadrants)
    switch (quadrant) {
      case "topLeft":
        context.fillRect(rect2.x, rect2.y, halfWidth, halfHeight);
        break;
      case "topRight":
        context.fillRect(rect2.x + halfWidth, rect2.y, halfWidth, halfHeight);
        break;
      case "bottomLeft":
        context.fillRect(rect2.x, rect2.y + halfHeight, halfWidth, halfHeight);
        break;
      case "bottomRight":
        context.fillRect(rect2.x + halfWidth, rect2.y + halfHeight, halfWidth, halfHeight);
        break;
    }
}
function drawShade(context, rect2, density) {
  let pixels = density === "light" ? [[0, 0]] : density === "medium" ? [[0, 0], [1, 1]] : [
    [0, 0],
    [1, 0],
    [0, 1]
  ];
  for (let y = rect2.y;y < rect2.y + rect2.height; y += 2)
    for (let x = rect2.x;x < rect2.x + rect2.width; x += 2)
      for (let [px, py] of pixels) {
        let dotX = x + (px ?? 0), dotY = y + (py ?? 0);
        if (dotX < rect2.x + rect2.width && dotY < rect2.y + rect2.height)
          context.fillRect(dotX, dotY, 1, 1);
      }
}
var brailleSubpixels = [
  [
    1,
    0,
    0
  ],
  [
    8,
    1,
    0
  ],
  [
    2,
    0,
    1
  ],
  [
    16,
    1,
    1
  ],
  [
    4,
    0,
    2
  ],
  [
    32,
    1,
    2
  ],
  [
    64,
    0,
    3
  ],
  [
    128,
    1,
    3
  ]
];
function drawBraille(context, codePoint, rect2) {
  let mask = codePoint - 10240;
  if (mask === 0)
    return !0;
  let cellWidth = rect2.width / 2, rowHeight = rect2.height / 4;
  for (let [bit, col, row] of brailleSubpixels) {
    if ((mask & bit) === 0)
      continue;
    let x = rect2.x + col * cellWidth, y = rect2.y + row * rowHeight;
    context.fillRect(x, y, cellWidth, rowHeight);
  }
  return !0;
}

// dist/src/ImageAllocationBudget.js
function admitsImageBytes(bytes) {
  let size = imageSize(bytes);
  return size !== void 0 && admitsImageSize(...size);
}
function admitsImageSize(width, height) {
  return Number.isInteger(width) && Number.isInteger(height) && width > 0 && height > 0 && width <= 8192 && height <= 8192 && width * height <= 16777216;
}
function imageSize(bytes) {
  let view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (bytes.length >= 24 && view.getUint32(0) === 2303741511 && view.getUint32(4) === 218765834 && view.getUint32(12) === 1229472850)
    return [view.getUint32(16), view.getUint32(20)];
  if (bytes.length >= 10 && view.getUint32(0) === 1195984440 && (bytes[4] === 55 || bytes[4] === 57) && bytes[5] === 97)
    return [view.getUint16(6, !0), view.getUint16(8, !0)];
  if (bytes.length < 4 || view.getUint16(0) !== 65496)
    return;
  let offset2 = 2;
  while (offset2 < bytes.length) {
    if (bytes[offset2++] !== 255)
      return;
    while (bytes[offset2] === 255)
      offset2++;
    let marker = bytes[offset2++];
    if (marker === void 0 || marker === 218 || marker === 217)
      return;
    if (marker === 1 || marker >= 208 && marker <= 215)
      continue;
    if (offset2 + 2 > bytes.length)
      return;
    let length = view.getUint16(offset2);
    if (length < 2 || offset2 + length > bytes.length)
      return;
    if (marker >= 192 && marker <= 207 && marker !== 196 && marker !== 200 && marker !== 204) {
      if (length < 8)
        return;
      return [view.getUint16(offset2 + 5), view.getUint16(offset2 + 3)];
    }
    offset2 += length;
  }
}

// dist/src/SurfacePainterConformanceControl.js
var canvasControls = /* @__PURE__ */ new WeakMap;
function registerCanvasSurfacePainterConformanceControl(painter, control) {
  canvasControls.set(painter, control);
}

// dist/src/CanvasSurfacePainter.js
var MAX_DECODED_IMAGE_CACHE_BYTES = 67108864, CanvasSurfacePainter = class {
  imageCache = /* @__PURE__ */ new Map;
  unresolvedImageIds = /* @__PURE__ */ new Set;
  unresolvedImagePayloadCharacters = 0;
  imageDecoder;
  onImagePayloadMiss;
  maxDecodedImageCacheEntries;
  maxDecodedImageCacheBytes;
  decodedImageCount = 0;
  decodedImageBytes = 0;
  visibleImageIds = /* @__PURE__ */ new Set;
  inactiveDecodedImageIds = /* @__PURE__ */ new Set;
  disposed = !1;
  canvas;
  requestRedraw = () => {};
  lastEpoch;
  forcedColors = !1;
  pendingImagePayloadMissIds = /* @__PURE__ */ new Set;
  imagePayloadMissScheduled = !1;
  constructor(options = {}) {
    this.imageDecoder = options.decodeImage ?? decodeImage, this.onImagePayloadMiss = options.onImagePayloadMiss ?? (() => {}), this.maxDecodedImageCacheEntries = cacheLimit(options.maxDecodedImageCacheEntries, 256), this.maxDecodedImageCacheBytes = cacheLimit(options.maxDecodedImageCacheBytes, MAX_DECODED_IMAGE_CACHE_BYTES), registerCanvasSurfacePainterConformanceControl(this, {
      evictImages: (ids) => {
        for (let id of ids)
          this.removeCachedImage(id);
      },
      visibleImageIDs: (images) => [...new Set(images.filter(isPaintableHostWireImage).filter((image) => this.imageCache.get(image.id)?.image !== void 0).map((image) => image.id))].sort()
    });
  }
  attach(canvas, requestRedraw) {
    if (this.disposed)
      return;
    this.canvas = canvas, this.requestRedraw = requestRedraw;
  }
  paint(metrics, frame, damage, recoveredImagePayloadIds = []) {
    if (this.disposed)
      return;
    let canvas = this.canvas, context = canvas?.getContext("2d");
    if (!canvas || !context)
      return;
    if (frame?.epoch !== void 0 && frame.epoch !== this.lastEpoch) {
      this.lastEpoch = frame.epoch;
      for (let cached of this.imageCache.values())
        if (!cached.image)
          cached.missReported = !1;
    }
    this.sweepUnresolvedImages(frame?.images), this.visibleImageIds = new Set((frame?.images ?? []).filter(isPaintableHostWireImage).map((image) => image.id)), this.inactiveDecodedImageIds.clear();
    for (let [id, cached] of this.imageCache)
      if (cached.image && !this.visibleImageIds.has(id) && isWebHostImageRecoveryId(id))
        this.inactiveDecodedImageIds.add(id);
    this.trimDecodedImages();
    let forcedColors = globalThis.matchMedia?.("(forced-colors: active)").matches ?? !1, colorsChanged = forcedColors !== this.forcedColors;
    this.forcedColors = forcedColors;
    let dirtyRegion = frame && !colorsChanged ? this.dirtyRegionForDamage(damage, frame, metrics) : void 0, recoveredPayloadIds = new Set(recoveredImagePayloadIds);
    if (dirtyRegion?.rects.length === 0) {
      this.prepareImages(frame?.images ?? [], recoveredPayloadIds);
      return;
    }
    let scale = metrics.pixelScale ?? (globalThis.window?.devicePixelRatio || 1);
    if (context.setTransform(scale, 0, 0, scale, 0, 0), context.textBaseline = "alphabetic", context.fillStyle = forcedColors ? "Canvas" : webTUITerminalBackgroundColor(metrics.style), dirtyRegion)
      for (let rect2 of dirtyRegion.rects)
        context.clearRect(rect2.x, rect2.y, rect2.width, rect2.height), context.fillRect(rect2.x, rect2.y, rect2.width, rect2.height);
    else
      context.clearRect(0, 0, canvas.width / scale, canvas.height / scale), context.fillRect(0, 0, canvas.width / scale, canvas.height / scale);
    if (!frame)
      return;
    if (dirtyRegion) {
      context.save(), context.beginPath();
      for (let rect2 of dirtyRegion.rects)
        context.rect(rect2.x, rect2.y, rect2.width, rect2.height);
      context.clip();
    }
    try {
      this.drawRows(context, frame, metrics, dirtyRegion), this.drawImages(context, frame.images ?? [], metrics, dirtyRegion, recoveredPayloadIds);
    } finally {
      if (dirtyRegion)
        context.restore();
    }
  }
  dispose() {
    if (this.disposed)
      return;
    this.disposed = !0, this.canvas = void 0, this.requestRedraw = () => {};
    for (let id of this.imageCache.keys())
      this.removeCachedImage(id);
    this.visibleImageIds.clear(), this.inactiveDecodedImageIds.clear(), this.pendingImagePayloadMissIds.clear();
  }
  drawRows(context, frame, metrics, dirtyRegion) {
    if (dirtyRegion) {
      for (let [y, ranges] of dirtyRegion.rows) {
        let row = frame.rows[y] ?? [];
        this.drawRow(context, frame, metrics, row, y, ranges);
      }
      return;
    }
    for (let y = 0;y < frame.rows.length; y += 1) {
      let row = frame.rows[y] ?? [];
      this.drawRow(context, frame, metrics, row, y);
    }
  }
  drawRow(context, frame, metrics, row, y, ranges) {
    for (let cell of row) {
      let [x, text, span, styleIndex] = cell;
      if (ranges !== void 0 && !cellIntersectsRanges(x, span, ranges))
        continue;
      let style = frame.styles[styleIndex] ?? void 0;
      this.drawCell(context, metrics, x, y, text, span, style);
    }
  }
  drawImages(context, images, metrics, dirtyRegion, recoveredPayloadIds) {
    let missingPayloadIds = /* @__PURE__ */ new Set;
    for (let image of images) {
      if (!isPaintableHostWireImage(image))
        continue;
      this.drawImage(context, image, metrics, dirtyRegion, missingPayloadIds, recoveredPayloadIds);
    }
    this.reportImagePayloadMisses(missingPayloadIds);
  }
  prepareImages(images, recoveredPayloadIds) {
    let missingPayloadIds = /* @__PURE__ */ new Set;
    for (let image of images) {
      if (!isPaintableHostWireImage(image))
        continue;
      this.cachedImage(image, missingPayloadIds, recoveredPayloadIds);
    }
    this.reportImagePayloadMisses(missingPayloadIds);
  }
  drawImage(context, image, metrics, dirtyRegion, missingPayloadIds, recoveredPayloadIds) {
    let [boundsX, boundsY, boundsWidth, boundsHeight] = image.bounds, [clipX, clipY, clipWidth, clipHeight] = image.visibleBounds;
    if (boundsWidth <= 0 || boundsHeight <= 0 || clipWidth <= 0 || clipHeight <= 0)
      return;
    let decodedImage = this.cachedImage(image, missingPayloadIds, recoveredPayloadIds);
    if (!decodedImage)
      return;
    if (dirtyRegion && !dirtyRegionIntersectsCellRect(dirtyRegion, clipX, clipY, clipWidth, clipHeight))
      return;
    context.save(), context.beginPath(), context.rect(clipX * metrics.cellWidth, clipY * metrics.cellHeight, clipWidth * metrics.cellWidth, clipHeight * metrics.cellHeight), context.clip(), context.globalAlpha = normalizedImageOpacity(image.opacity), context.drawImage(decodedImage, boundsX * metrics.cellWidth, boundsY * metrics.cellHeight, boundsWidth * metrics.cellWidth, boundsHeight * metrics.cellHeight), context.restore();
  }
  cachedImage(image, missingPayloadIds, recoveredPayloadIds) {
    if (!isSupportedImageFormat(image.format))
      return;
    let cached = this.imageCache.get(image.id);
    if (cached?.image)
      return this.imageCache.delete(image.id), this.imageCache.set(image.id, cached), cached.image;
    let beginsRecoveredGeneration = image.dataBase64 !== void 0 && recoveredPayloadIds.delete(image.id);
    if (image.dataBase64 !== void 0 && (cached?.payload === void 0 || beginsRecoveredGeneration)) {
      if (!this.canTrackUnresolvedImage(image.id, image.dataBase64))
        return;
      cached = {
        payload: image.dataBase64,
        retries: 0
      }, this.setUnresolvedImage(image.id, cached);
    } else if (!cached) {
      if (!isWebHostImageRecoveryId(image.id))
        return;
      if (!this.canTrackUnresolvedImage(image.id))
        return;
      cached = { missReported: !1 }, this.setUnresolvedImage(image.id, cached), missingPayloadIds.add(image.id);
      return;
    }
    let attempts = cached.retries ?? 0;
    if (cached.payload === void 0) {
      if (!cached.missReported)
        cached.missReported = !0, missingPayloadIds.add(image.id);
      return;
    }
    if (attempts >= 3) {
      if (!cached.missReported)
        cached.missReported = !0, missingPayloadIds.add(image.id);
      return;
    }
    if (!cached.promise) {
      let nextAttempts = attempts + 1, promise = this.imageDecoder(cached.payload, image.format, image.id);
      cached.promise = promise, cached.retries = nextAttempts, promise.then((decodedImage) => {
        if (this.imageCache.get(image.id)?.promise !== promise) {
          closeDecodedImage(decodedImage);
          return;
        }
        this.removeUnresolvedImage(image.id);
        let decodedBytes = estimatedDecodedImageBytes(decodedImage);
        this.imageCache.delete(image.id), this.imageCache.set(image.id, {
          image: decodedImage,
          decodedBytes
        }), this.decodedImageCount += 1, this.decodedImageBytes += decodedBytes, this.trimDecodedImages(), this.requestRedraw();
      }).catch(() => {
        let latest = this.imageCache.get(image.id);
        if (latest?.promise !== promise)
          return;
        if (latest.promise = void 0, (latest.retries ?? 0) >= 3 && !latest.missReported) {
          if (latest.missReported = !0, isWebHostImageRecoveryId(image.id))
            this.scheduleImagePayloadMiss(image.id);
        }
        this.requestRedraw();
      });
    }
  }
  canTrackUnresolvedImage(id, payload) {
    let existing = this.imageCache.get(id), existingPayloadCharacters = existing?.image ? 0 : existing?.payload?.length ?? 0, nextPayloadCharacters = this.unresolvedImagePayloadCharacters - existingPayloadCharacters + (payload?.length ?? 0);
    return (this.unresolvedImageIds.has(id) || this.unresolvedImageIds.size < 256) && nextPayloadCharacters <= 67108864;
  }
  removeCachedImage(id) {
    let cached = this.imageCache.get(id);
    if (cached?.image)
      this.decodedImageCount -= 1, this.decodedImageBytes -= cached.decodedBytes ?? 0, closeDecodedImage(cached.image);
    this.removeUnresolvedImage(id), this.imageCache.delete(id), this.inactiveDecodedImageIds.delete(id), this.pendingImagePayloadMissIds.delete(id);
  }
  trimDecodedImages() {
    for (let id of this.inactiveDecodedImageIds) {
      if (this.decodedImageCount <= this.maxDecodedImageCacheEntries && this.decodedImageBytes <= this.maxDecodedImageCacheBytes)
        break;
      this.removeCachedImage(id);
    }
  }
  setUnresolvedImage(id, cached) {
    let existing = this.imageCache.get(id);
    if (this.unresolvedImageIds.has(id))
      this.unresolvedImagePayloadCharacters -= existing?.payload?.length ?? 0;
    this.imageCache.set(id, cached), this.unresolvedImageIds.add(id), this.unresolvedImagePayloadCharacters += cached.payload?.length ?? 0, this.pendingImagePayloadMissIds.delete(id);
  }
  removeUnresolvedImage(id) {
    if (!this.unresolvedImageIds.delete(id))
      return;
    this.unresolvedImagePayloadCharacters -= this.imageCache.get(id)?.payload?.length ?? 0, this.pendingImagePayloadMissIds.delete(id);
  }
  sweepUnresolvedImages(images) {
    let presentedIds = /* @__PURE__ */ new Set;
    for (let image of images ?? []) {
      if (!this.unresolvedImageIds.has(image.id))
        continue;
      if (isPaintableHostWireImage(image))
        presentedIds.add(image.id);
    }
    for (let id of this.unresolvedImageIds) {
      if (presentedIds.has(id))
        continue;
      this.removeUnresolvedImage(id), this.imageCache.delete(id);
    }
  }
  reportImagePayloadMisses(ids) {
    if (ids.size === 0)
      return;
    let candidateIds = [...ids].sort();
    this.applyImagePayloadMissAdmission(candidateIds, this.onImagePayloadMiss(candidateIds));
  }
  scheduleImagePayloadMiss(id) {
    if (this.pendingImagePayloadMissIds.add(id), this.imagePayloadMissScheduled)
      return;
    this.imagePayloadMissScheduled = !0, queueMicrotask(() => {
      if (this.imagePayloadMissScheduled = !1, this.disposed)
        return;
      let ids = [...this.pendingImagePayloadMissIds].sort();
      if (this.pendingImagePayloadMissIds.clear(), ids.length > 0)
        this.applyImagePayloadMissAdmission(ids, this.onImagePayloadMiss(ids));
    });
  }
  applyImagePayloadMissAdmission(candidateIds, admittedIds) {
    let acceptedIds = new Set(Array.isArray(admittedIds) ? admittedIds : candidateIds);
    for (let id of candidateIds) {
      let cached = this.imageCache.get(id);
      if (cached && !cached.image)
        cached.missReported = acceptedIds.has(id);
    }
  }
  drawCell(context, metrics, x, y, text, span, style) {
    let rectX = x * metrics.cellWidth, rectY = y * metrics.cellHeight, width = Math.max(1, span) * metrics.cellWidth, reversed = !!((style?.em ?? 0) & 16), background = this.forcedColors ? reversed ? "CanvasText" : "Canvas" : resolvedSurfaceBackground(style, metrics.style), foreground = this.forcedColors ? reversed ? "Canvas" : "CanvasText" : resolvedSurfaceForeground(style, metrics.style), opacity = style?.opacity ?? 1;
    if (background)
      context.globalAlpha = opacity, context.fillStyle = background, context.fillRect(rectX, rectY, width, metrics.cellHeight);
    if (text !== " " || style?.underline || style?.strikethrough) {
      context.save(), context.beginPath(), context.rect(rectX, rectY, width, metrics.cellHeight), context.clip();
      try {
        if (context.globalAlpha = opacity, text !== " ") {
          if (context.fillStyle = foreground, context.strokeStyle = foreground, !canRenderGeometricGlyph(text) || !emitGlyphGeometry(context, text, {
            x: rectX,
            y: rectY,
            width,
            height: metrics.cellHeight
          }))
            context.font = fontForStyle(metrics.style, style), context.fillText(text, rectX, rectY + Math.floor((metrics.cellHeight + metrics.style.fontSize) / 2) - 2);
        }
        this.drawTextLine(context, metrics, rectX, rectY, width, style?.underline, "underline", foreground), this.drawTextLine(context, metrics, rectX, rectY, width, style?.strikethrough, "strike", foreground);
      } finally {
        context.restore();
      }
    }
    context.globalAlpha = 1;
  }
  dirtyRegionForDamage(damage, frame, metrics) {
    if (!damage || damage.requiresFullTextRepaint || damage.requiresFullGraphicsReplay)
      return;
    let rects = [], rows = /* @__PURE__ */ new Map;
    for (let [row, ranges] of damage.textRows) {
      if (row < 0 || row >= frame.height)
        continue;
      if (ranges.length === 0) {
        rects.push(cellRect(metrics, 0, row, frame.width)), rows.set(row, "full");
        continue;
      }
      let rowRanges = rows.get(row) === "full" ? [] : [...rows.get(row) ?? []];
      for (let [start, end] of ranges) {
        let lowerBound = Math.max(0, Math.min(frame.width, Math.floor(start))), upperBound = Math.max(lowerBound, Math.min(frame.width, Math.ceil(end)));
        if (lowerBound >= upperBound)
          continue;
        rects.push(cellRect(metrics, lowerBound, row, upperBound - lowerBound)), rowRanges.push({
          start: lowerBound,
          end: upperBound
        });
      }
      if (rows.get(row) !== "full" && rowRanges.length > 0)
        rows.set(row, normalizeCellRanges(rowRanges));
    }
    return {
      rects,
      rows
    };
  }
  drawTextLine(context, metrics, x, y, width, line, placement, fallbackColor) {
    if (!line)
      return;
    context.strokeStyle = this.forcedColors ? fallbackColor : line.color ?? fallbackColor, context.fillStyle = this.forcedColors ? fallbackColor : line.color ?? fallbackColor;
    let lineY = placement === "underline" ? y + metrics.cellHeight - 2 : y + Math.floor(metrics.cellHeight / 2);
    emitTextDecoration(context, line.pattern, x, lineY, width);
  }
};
function cacheLimit(value, fallback) {
  return value !== void 0 && Number.isFinite(value) ? Math.max(0, Math.floor(value)) : fallback;
}
function estimatedDecodedImageBytes(image) {
  let dimensions = image, width = dimensions.naturalWidth ?? dimensions.width, height = dimensions.naturalHeight ?? dimensions.height;
  if (typeof width !== "number" || typeof height !== "number" || !Number.isFinite(width) || !Number.isFinite(height) || width < 0 || height < 0)
    return 0;
  return Math.min(Number.MAX_SAFE_INTEGER, Math.ceil(width) * Math.ceil(height) * 4);
}
function closeDecodedImage(image) {
  image.close?.();
}
function normalizedImageOpacity(opacity) {
  if (opacity === void 0 || !Number.isFinite(opacity))
    return 1;
  return Math.max(0, Math.min(1, opacity));
}
function isPaintableHostWireImage(image) {
  let [, , boundsWidth, boundsHeight] = image.bounds, [, , clipWidth, clipHeight] = image.visibleBounds;
  return isSupportedImageFormat(image.format) && boundsWidth > 0 && boundsHeight > 0 && clipWidth > 0 && clipHeight > 0;
}
function cellRect(metrics, x, y, span) {
  return {
    x: x * metrics.cellWidth,
    y: y * metrics.cellHeight,
    width: Math.max(1, span) * metrics.cellWidth,
    height: metrics.cellHeight
  };
}
async function decodeImage(dataBase64, format) {
  let bytes = decodeBase64Bytes(dataBase64);
  if (!admitsImageBytes(bytes))
    throw Error("Image exceeds the raster budget or has an unsupported container");
  if (format === "gif")
    bytes = firstGifFrame(bytes);
  let blob = new Blob([bytes], { type: `image/${format}` });
  if (typeof createImageBitmap === "function")
    return createImageBitmap(blob);
  return new Promise((resolve, reject) => {
    let image = new Image, url = URL.createObjectURL(blob);
    image.onload = () => {
      URL.revokeObjectURL(url), resolve(image);
    }, image.onerror = () => {
      URL.revokeObjectURL(url), reject(/* @__PURE__ */ Error(`Failed to decode ${format} image`));
    }, image.src = url;
  });
}
function decodeBase64Bytes(value) {
  if (typeof atob === "function") {
    let binary = atob(value), bytes = new Uint8Array(binary.length);
    for (let index = 0;index < binary.length; index += 1)
      bytes[index] = binary.charCodeAt(index);
    return bytes;
  }
  return new Uint8Array(Buffer.from(value, "base64"));
}
function normalizeCellRanges(ranges) {
  let sorted = ranges.filter((range) => range.end > range.start).sort((lhs, rhs) => lhs.start - rhs.start || lhs.end - rhs.end), normalized = [];
  for (let range of sorted) {
    let previous = normalized[normalized.length - 1];
    if (previous && range.start <= previous.end) {
      previous.end = Math.max(previous.end, range.end);
      continue;
    }
    normalized.push({ ...range });
  }
  return normalized;
}
function cellIntersectsRanges(x, span, ranges) {
  if (ranges === "full")
    return !0;
  let start = Math.floor(x), end = start + Math.max(1, Math.ceil(span));
  return ranges.some((range) => start < range.end && end > range.start);
}
function dirtyRegionIntersectsCellRect(region, x, y, width, height) {
  let startRow = Math.max(0, Math.floor(y)), endRow = Math.max(startRow, Math.ceil(y + height)), rectRange = {
    start: Math.floor(x),
    end: Math.floor(x) + Math.max(1, Math.ceil(width))
  };
  for (let row = startRow;row < endRow; row += 1) {
    let ranges = region.rows.get(row);
    if (!ranges)
      continue;
    if (cellIntersectsRanges(rectRange.start, rectRange.end - rectRange.start, ranges))
      return !0;
  }
  return !1;
}

// dist/src/HostGeometrySession.js
var HostGeometrySession = class {
  acknowledged = !1;
  sentRevision;
  latest;
  presentedRevision;
  presentedViewportRevision;
  hasPresentedFrame = !1;
  get negotiated() {
    return this.acknowledged;
  }
  get allowsPointer() {
    return this.hasPresentedFrame;
  }
  get pointerRevision() {
    return this.acknowledged ? this.presentedRevision : void 0;
  }
  get pointerViewportRevision() {
    return this.presentedViewportRevision;
  }
  request(geometry) {
    if (!isHostGeometryRequest(geometry))
      throw RangeError("Invalid host geometry request");
    if (this.latest && geometry.revision < this.latest.revision)
      throw RangeError("Geometry revision cannot regress");
    if (this.latest && geometry.revision === this.latest.revision && [
      "columns",
      "rows",
      "cellWidth",
      "cellHeight"
    ].some((key) => this.latest[key] !== geometry[key]))
      throw RangeError("A geometry revision cannot name different metrics");
    this.latest = Object.freeze({ ...geometry });
  }
  observe(frame) {
    if (frame.geometryRevision === 0)
      this.acknowledged = !0;
  }
  takeRequest() {
    if (!this.acknowledged || !this.latest || this.sentRevision === this.latest.revision)
      return;
    return this.sentRevision = this.latest.revision, this.latest;
  }
  canPresent(frame) {
    if (!this.acknowledged)
      return frame?.geometryRevision === void 0;
    return !!frame && !!this.latest && frame.geometryRevision === this.latest.revision && (frame.viewportRevision === void 0 ? frame.width === this.latest.columns && frame.height === this.latest.rows : frame.width <= this.latest.columns && frame.height <= this.latest.rows);
  }
  didPresent(frame) {
    if (!this.canPresent(frame))
      throw Error("Presentation does not match requested geometry");
    this.presentedRevision = frame?.geometryRevision, this.presentedViewportRevision = frame?.viewportRevision, this.hasPresentedFrame = frame !== void 0;
  }
  resetConnection() {
    this.acknowledged = !1, this.sentRevision = void 0, this.presentedRevision = void 0, this.presentedViewportRevision = void 0, this.hasPresentedFrame = !1;
  }
};

// dist/src/PointerGeometry.js
function cellLocationForEvent(event, metrics) {
  let location = rawCellLocationForEvent(event, metrics);
  if (!location)
    return;
  let cellX = Math.floor(location.x), cellY = Math.floor(location.y);
  if (cellX < 0 || cellY < 0 || cellX >= metrics.columns || cellY >= metrics.rows)
    return;
  return location;
}
function rawCellLocationForEvent(event, metrics) {
  let rect2 = metrics.rect;
  if (!rect2)
    return;
  return {
    x: (event.clientX - rect2.left) / metrics.cellWidth,
    y: (event.clientY - rect2.top) / metrics.cellHeight
  };
}
function linkTargetAt(links, linkTargets, location) {
  if (!links || !linkTargets || linkTargets.length === 0)
    return;
  let cellX = Math.floor(location.x), cellY = Math.floor(location.y);
  for (let [row, runs] of links) {
    if (row !== cellY)
      continue;
    for (let [x, span, targetIndex] of runs)
      if (cellX >= x && cellX < x + span)
        return linkTargets[targetIndex];
  }
}
function wheelTargetCanScroll(regions, location, deltaX, deltaY) {
  if (!regions || regions.length === 0)
    return !1;
  let cellX = Math.floor(location.x), cellY = Math.floor(location.y);
  for (let region of regions) {
    let [rx, ry, rw, rh] = region.rect;
    if (cellX < rx || cellY < ry || cellX >= rx + rw || cellY >= ry + rh)
      continue;
    if (regionCanScrollInDirection(region, deltaX, deltaY))
      return !0;
  }
  return !1;
}
function touchPanDirections(frame, location) {
  let drag = frame?.dragRegions?.some(([x, y, w, h]) => location.x >= x && location.x < x + w && location.y >= y && location.y < y + h), canPan = (dx, dy) => drag || wheelTargetCanScroll(frame?.scrollRegions, location, -dx, -dy), directions = {
    left: canPan(-1, 0),
    right: canPan(1, 0),
    up: canPan(0, -1),
    down: canPan(0, 1)
  };
  return directions.left || directions.right || directions.up || directions.down ? directions : void 0;
}
function regionCanScrollInDirection(region, deltaX, deltaY) {
  let [, , viewportWidth, viewportHeight] = region.rect, [offsetX, offsetY] = region.offset, [contentWidth, contentHeight] = region.content, maxX = Math.max(0, contentWidth - viewportWidth), maxY = Math.max(0, contentHeight - viewportHeight), clampedX = Math.min(Math.max(0, offsetX), maxX), clampedY = Math.min(Math.max(0, offsetY), maxY);
  if (deltaY > 0 && clampedY < maxY)
    return !0;
  if (deltaY < 0 && clampedY > 0)
    return !0;
  if (deltaX > 0 && clampedX < maxX)
    return !0;
  if (deltaX < 0 && clampedX > 0)
    return !0;
  return !1;
}

// dist/src/SurfacePaintScheduler.js
function defaultAnimationFrameScheduler() {
  let { requestAnimationFrame: request, cancelAnimationFrame: cancel } = globalThis;
  if (typeof request !== "function" || typeof cancel !== "function")
    return;
  return {
    requestAnimationFrame: (callback) => request.call(globalThis, callback),
    cancelAnimationFrame: (handle) => cancel.call(globalThis, handle)
  };
}
var SurfacePaintScheduler = class {
  animationFrames;
  paint;
  canPresent;
  onResourceLimit;
  pending;
  lastPaintedFrame;
  handle;
  disposed = !1;
  held = !1;
  presentedFrames = 0;
  paints = 0;
  coalescedFrames = 0;
  resourceLimitExceeded = !1;
  constructor(animationFrames, paint, canPresent = () => !0, onResourceLimit = () => {}) {
    this.animationFrames = animationFrames, this.paint = paint, this.canPresent = canPresent, this.onResourceLimit = onResourceLimit;
  }
  get statistics() {
    return {
      presentedFrames: this.presentedFrames,
      paints: this.paints,
      coalescedFrames: this.coalescedFrames,
      pending: this.pending !== void 0,
      carriedImagePayloadBytes: [...this.pending?.carriedImagePayloads.values() ?? []].reduce((total, value) => total + value.length * 2, 0),
      queuedAnnouncements: this.pending?.accessibilityAnnouncements.length ?? 0,
      queuedAnnouncementBytes: this.pending?.announcementBytes ?? 0,
      resourceLimitExceeded: this.resourceLimitExceeded
    };
  }
  get batchesPaints() {
    return this.animationFrames !== void 0;
  }
  present(frame, recoveredImagePayloadIds = []) {
    if (this.disposed)
      return;
    this.presentedFrames += 1;
    let pending = this.pending, keepEligibleCandidate = !this.canPresent(frame) && pending?.frame !== void 0 && this.canPresent(pending.frame), damage = promotesToFullRepaint(pending ? pending.frame : this.lastPaintedFrame, frame) ? void 0 : pending ? unionHostWireDamage(pending.damage, frame.damage) : frame.damage, next = pending ?? {
      frame: void 0,
      damage: void 0,
      carriedImagePayloads: /* @__PURE__ */ new Map,
      recoveredImagePayloadIds: /* @__PURE__ */ new Set,
      accessibilityAnnouncements: [],
      coalescedFrameCount: 0,
      announcementBytes: 0
    };
    if (pending?.frame && pending.frame !== this.lastPaintedFrame) {
      for (let image of pending.frame.images ?? [])
        if (image.dataBase64 !== void 0)
          next.carriedImagePayloads.set(image.id, image.dataBase64);
      next.coalescedFrameCount += 1, this.coalescedFrames += 1;
    }
    if (keepEligibleCandidate) {
      for (let image of frame.images ?? [])
        if (image.dataBase64 !== void 0)
          next.carriedImagePayloads.set(image.id, image.dataBase64);
      next.damage = void 0;
    } else
      next.frame = frame, next.damage = damage;
    let visibleIDs = new Set(next.frame?.images?.map((image) => image.id)), carriedBytes = 0;
    for (let [id, payload] of next.carriedImagePayloads) {
      let bytes2 = payload.length * 2;
      if (!visibleIDs.has(id) || carriedBytes + bytes2 > 67108864)
        next.carriedImagePayloads.delete(id);
      else
        carriedBytes += bytes2;
    }
    for (let id of next.recoveredImagePayloadIds)
      if (!visibleIDs.has(id))
        next.recoveredImagePayloadIds.delete(id);
    for (let id of recoveredImagePayloadIds) {
      if (next.recoveredImagePayloadIds.size >= 1024)
        next.recoveredImagePayloadIds.delete(next.recoveredImagePayloadIds.values().next().value);
      next.recoveredImagePayloadIds.add(id);
    }
    let announcements = frame.accessibilityAnnouncements ?? [], bytes = announcements.reduce((total, item) => total + item.message.length * 2, 0);
    if (next.accessibilityAnnouncements.length + announcements.length > 1024 || next.announcementBytes + bytes > 262144) {
      this.resourceLimitExceeded = !0, this.dispose(), this.onResourceLimit("WebHost stopped: the pending announcement queue exceeded 1,024 messages or 256 KiB. Reload the scene to restart.");
      return;
    }
    next.announcementBytes += bytes, next.accessibilityAnnouncements.push(...announcements), this.pending = next, this.schedule();
  }
  requestRepaint() {
    if (this.disposed)
      return;
    this.promoteToFullRepaint(), this.schedule();
  }
  repaintNow() {
    if (this.disposed)
      return;
    this.promoteToFullRepaint(), this.flush();
  }
  flush() {
    if (this.disposed || this.held)
      return;
    this.cancelScheduled();
    let pending = this.pending;
    if (!pending)
      return;
    if (!this.canPresent(pending.frame))
      return;
    this.pending = void 0;
    let frame = pending.frame ? spliceCarriedImagePayloads(pending.frame, pending.carriedImagePayloads) : void 0;
    this.lastPaintedFrame = frame, this.paints += 1, this.paint({
      frame,
      damage: pending.damage,
      recoveredImagePayloadIds: [...pending.recoveredImagePayloadIds].sort(),
      accessibilityAnnouncements: pending.accessibilityAnnouncements,
      coalescedFrameCount: pending.coalescedFrameCount
    });
  }
  reprojectVisible() {
    if (this.disposed || !this.lastPaintedFrame)
      return;
    this.paints++, this.paint({
      frame: this.lastPaintedFrame,
      damage: void 0,
      recoveredImagePayloadIds: [],
      accessibilityAnnouncements: [],
      coalescedFrameCount: 0
    });
  }
  resetSession() {
    this.cancelScheduled(), this.pending = void 0, this.lastPaintedFrame = void 0;
  }
  dispose() {
    if (this.disposed)
      return;
    this.cancelScheduled(), this.pending = void 0, this.lastPaintedFrame = void 0, this.disposed = !0;
  }
  promoteToFullRepaint() {
    if (this.pending) {
      this.pending.damage = void 0;
      return;
    }
    this.pending = {
      frame: this.lastPaintedFrame,
      damage: void 0,
      carriedImagePayloads: /* @__PURE__ */ new Map,
      recoveredImagePayloadIds: /* @__PURE__ */ new Set,
      accessibilityAnnouncements: [],
      coalescedFrameCount: 0,
      announcementBytes: 0
    };
  }
  schedule() {
    if (this.held)
      return;
    if (this.pending && !this.canPresent(this.pending.frame))
      return;
    if (!this.animationFrames) {
      this.flush();
      return;
    }
    if (this.handle !== void 0)
      return;
    this.handle = this.animationFrames.requestAnimationFrame(() => {
      this.handle = void 0, this.flush();
    });
  }
  cancelScheduled() {
    if (this.handle === void 0)
      return;
    this.animationFrames?.cancelAnimationFrame(this.handle), this.handle = void 0;
  }
  setHeld(held) {
    if (this.disposed || held === this.held)
      return;
    if (this.held = held, held)
      this.cancelScheduled();
    else if (this.pending)
      this.schedule();
  }
};
function promotesToFullRepaint(previous, frame) {
  return previous === void 0 || previous.width !== frame.width || previous.height !== frame.height || previous.epoch !== frame.epoch || previous.geometryRevision !== frame.geometryRevision || frame.damage === void 0;
}
function spliceCarriedImagePayloads(frame, carried) {
  if (carried.size === 0 || !frame.images?.length)
    return frame;
  let spliced = !1, images = frame.images.map((image) => {
    if (image.dataBase64 !== void 0)
      return image;
    let payload = carried.get(image.id);
    if (payload === void 0)
      return image;
    return spliced = !0, {
      ...image,
      dataBase64: payload
    };
  });
  return spliced ? {
    ...frame,
    images
  } : frame;
}
function unionHostWireDamage(a, b) {
  if (!a || !b)
    return;
  let rows = /* @__PURE__ */ new Map;
  for (let [row, ranges] of [...a.textRows, ...b.textRows]) {
    let existing = rows.get(row);
    if (existing === "full")
      continue;
    if (ranges.length === 0) {
      rows.set(row, "full");
      continue;
    }
    rows.set(row, existing ? [...existing, ...ranges] : [...ranges]);
  }
  return {
    textRows: [...rows.entries()].sort(([left], [right]) => left - right).map(([row, ranges]) => [row, ranges === "full" ? [] : mergeDamageRanges(ranges)]),
    requiresFullTextRepaint: a.requiresFullTextRepaint || b.requiresFullTextRepaint,
    requiresFullGraphicsReplay: a.requiresFullGraphicsReplay || b.requiresFullGraphicsReplay
  };
}
function mergeDamageRanges(ranges) {
  let sorted = [...ranges].sort(([left], [right]) => left - right), merged = [];
  for (let [start, end] of sorted) {
    let last = merged[merged.length - 1];
    if (last && start <= last[1])
      merged[merged.length - 1] = [last[0], Math.max(last[1], end)];
    else
      merged.push([start, end]);
  }
  return merged;
}

// dist/src/WebHostSceneRuntime.js
var runLogLine = /^\d{4}-\d\d-\d\dT[\d:.]+Z SwiftTUI runtime /;
function legacyWheelMode(captureWheelInput) {
  if (captureWheelInput === void 0)
    return "chain";
  return captureWheelInput ? "capture" : "passive";
}
function coarsePointerQuery() {
  if (typeof globalThis.matchMedia !== "function")
    return;
  try {
    return globalThis.matchMedia("(pointer: coarse)");
  } catch {
    return;
  }
}
function coarsePrimaryPointer() {
  return coarsePointerQuery()?.matches ?? !1;
}
var WebHostSceneRuntime = class {
  descriptor;
  element;
  terminalMount;
  bridge;
  onInput;
  onFrameDiagnostic;
  onSurfacePainted;
  synchronizeAccessibilityFocus;
  wheelMode;
  sceneFrame;
  painter;
  paintScheduler;
  inputEncoder = new InputEventEncoder;
  editing;
  editButton;
  awaitingConnectionFrame = !1;
  currentStyle;
  canvas;
  canvasScale = 1;
  focusOverlay;
  geometry;
  geometrySession = new HostGeometrySession;
  embeddingMount;
  geometryRefreshHandle;
  geometryDiagnostic;
  geometryMeasurable = !1;
  touchPan;
  touchHandleShift;
  capturedPointerId;
  canceledPointerId;
  capturedPointerLocation;
  capturedPointerRevision;
  capturedViewportRevision;
  paintedGeometryRevision;
  paintedViewportRevision;
  get pointerRevision() {
    return this.geometry ? this.geometrySession.pointerRevision : this.paintedViewportRevision !== void 0 ? this.paintedGeometryRevision : void 0;
  }
  get pointerViewportRevision() {
    return this.geometry ? this.geometrySession.pointerViewportRevision : this.paintedViewportRevision;
  }
  disposed = !1;
  reprojecting = !1;
  geometryWaitTimer;
  accessibilityTree;
  chrome;
  diagnosticText;
  debugBuild;
  issuesBeforeFirstFrame = "";
  resizeObserver;
  detachMetricObservers;
  detachInputHandlers;
  syncTouchMoveListener;
  currentFrame;
  columns = 80;
  rows = 24;
  cellWidth = 8;
  cellHeight = 18;
  surfaceCSSWidth;
  surfaceCSSHeight;
  activePointerButton = "primary";
  hasCapturedPointer = !1;
  onOpenHyperlink;
  pointerDownLinkTarget;
  lastSentResize;
  isVisible = !1;
  documentVisible = !0;
  runtimeSuspended = !1;
  suspendWhenHidden;
  lastSentPointerCapabilities = !1;
  detachPointerParadigmObserver;
  constructor(options) {
    this.descriptor = options.descriptor, this.embeddingMount = options.mount, this.currentStyle = normalizeWebHostTerminalStyle(options.style), this.bridge = options.bridge, this.onInput = (chunk) => {
      if (!this.awaitingConnectionFrame)
        options.onInput(chunk);
    }, this.editing = new BrowserEditingSession((chunk) => this.onInput(chunk), (description) => this.notifyRuntimeIssue({
      severity: "warning",
      code: "browser.editing",
      origin: "host",
      message: description,
      description
    }, !0)), this.onFrameDiagnostic = options.onFrameDiagnostic, this.onSurfacePainted = options.onSurfacePainted, this.synchronizeAccessibilityFocus = options.synchronizeAccessibilityFocus ?? !0, this.wheelMode = options.wheelMode ?? legacyWheelMode(options.captureWheelInput), this.sceneFrame = options.sceneFrame ?? "fill", this.painter = new CanvasSurfacePainter({ onImagePayloadMiss: (ids) => this.bridge?.requestImagePayloads?.(ids) });
    let paintScheduling = options.paintScheduling ?? defaultAnimationFrameScheduler();
    this.paintScheduler = new SurfacePaintScheduler(paintScheduling === "synchronous" ? void 0 : paintScheduling, (request) => this.paint(request), (frame) => !this.geometry || this.geometrySession.canPresent(frame), (message) => {
      if (options.onSceneFailure) {
        options.onSceneFailure(message, this.displayedOutput);
        return;
      }
      this.writeOutput(`${message}
`), this.bridge?.dispose();
    }), this.onOpenHyperlink = options.onOpenHyperlink, this.suspendWhenHidden = options.suspendWhenHidden ?? !0, this.element = document.createElement("section"), this.element.className = "webhost-scene", this.element.dataset.sceneId = options.descriptor.id, this.element.hidden = !0;
    let header = document.createElement("div");
    this.chrome = document.createElement("div"), this.chrome.className = "webhost-scene__chrome", this.editButton = document.createElement("button"), this.editButton.type = "button", this.editButton.textContent = "Edit", this.editButton.className = "webhost-scene__edit", this.editButton.hidden = !0, this.editButton.addEventListener("click", () => {
      if (this.editing.command("menu"))
        this.accessibilityTree?.focusEditor();
    }), this.chrome.append(header, this.editButton), header.className = "webhost-scene__header", header.textContent = options.descriptor.title ?? options.descriptor.id, this.terminalMount = document.createElement("div"), this.terminalMount.className = "webhost-scene__terminal", this.terminalMount.tabIndex = 0, this.element.append(this.chrome, this.terminalMount), options.mount.appendChild(this.element), this.applyVisibility();
  }
  async mount() {
    if (this.disposed)
      return;
    if (this.canvas)
      return;
    let canvas = document.createElement("canvas");
    if (canvas.className = "webhost-scene__surface", canvas.setAttribute("aria-hidden", "true"), this.canvas = canvas, this.painter.attach(canvas, () => this.paintScheduler.requestRepaint()), this.accessibilityTree = new AccessibilityTreeMounter((target, request, requestID) => {
      this.onInput(encodeAccessibilityActionMessage(target, request, requestID));
    }, this.onOpenHyperlink, this.editing), this.chrome.append(this.accessibilityTree.navigationElement), this.terminalMount.replaceChildren(canvas, this.accessibilityTree.element, this.accessibilityTree.announcerElement), this.focusOverlay = new CanvasFocusIndicator(this.terminalMount), this.focusOverlay.setTouchInput(coarsePrimaryPointer()), this.terminalMount.ownerDocument?.defaultView?.getComputedStyle)
      this.geometry = new CanvasGeometryController(this.terminalMount), this.paintScheduler.setHeld(!0);
    this.installInputHandlers(), this.installResizeObserver(), this.bridge?.bindOutput({
      resetSurfaceSession: () => {
        this.debugBuild = void 0, this.editing.reset(), this.inputEncoder.editingInputV2 = !1, this.editButton.hidden = !0, this.accessibilityTree?.resetSession(), this.awaitingConnectionFrame = !0, this.currentFrame = void 0, this.paintedGeometryRevision = void 0, this.paintedViewportRevision = void 0, this.finishGeometryWait(), this.geometrySession.resetConnection(), this.paintScheduler.resetSession(), this.terminalMount.setAttribute("aria-busy", "true"), this.lastSentResize = void 0, this.cancelGeometryPointer(), this.refreshGeometry();
      },
      presentSurface: (frame, recoveredImagePayloadIds) => this.presentSurface(frame, recoveredImagePayloadIds),
      writeClipboard: (text) => this.writeClipboard(text),
      notifyRuntimeIssue: (issue, raisedByPage) => this.notifyRuntimeIssue(issue, raisedByPage),
      recordFrameDiagnostic: (diagnostic) => this.recordFrameDiagnostic(diagnostic),
      writeOutput: (text) => this.writeOutput(text),
      writeError: (text) => this.writeError(text)
    }), this.applyStyle(this.currentStyle), this.bridge?.updateRenderStyle(this.currentStyle), this.installPointerParadigmObserver(), this.sendPointerCapabilitiesIfChanged(coarsePrimaryPointer()), this.measureCells(), this.resizeToMount();
  }
  setVisible(visible) {
    if (this.disposed)
      return;
    if (!visible)
      this.cancelGeometryPointer();
    if (this.isVisible = visible, this.editing.setVisible(this.isVisible && this.documentVisible), this.applyVisibility(), visible) {
      if (this.resizeToMount(), this.synchronizeAccessibilityFocus)
        this.terminalMount.focus?.({ preventScroll: !0 });
    }
    this.updateRuntimeSuspension();
  }
  setDocumentVisible(visible) {
    if (this.disposed)
      return;
    if (!visible)
      this.cancelGeometryPointer();
    let becameVisible = visible && !this.documentVisible;
    if (this.documentVisible = visible, this.editing.setVisible(this.isVisible && this.documentVisible), this.updateRuntimeSuspension(), becameVisible && this.paintScheduler.statistics.pending)
      this.paintScheduler.repaintNow();
  }
  get paintStatistics() {
    return this.paintScheduler.statistics;
  }
  updateRuntimeSuspension() {
    let suspended = this.suspendWhenHidden && (!this.isVisible || !this.documentVisible);
    if (suspended === this.runtimeSuspended)
      return;
    this.runtimeSuspended = suspended, this.onRuntimeSuspensionChange(suspended);
  }
  onRuntimeSuspensionChange(_suspended) {}
  setStyle(style) {
    if (this.disposed)
      return;
    this.currentStyle = normalizeWebHostTerminalStyle(style), this.applyStyle(this.currentStyle), this.bridge?.updateRenderStyle(this.currentStyle), this.measureCells(), this.resizeToMount();
  }
  resize(columns, rows) {
    this.columns = Math.max(1, Math.round(columns)), this.rows = Math.max(1, Math.round(rows)), this.paintScheduler.repaintNow();
  }
  get displayedOutput() {
    return diagnosticText(this.diagnosticText?.textContent);
  }
  writeOutput(text) {
    if (this.disposed)
      return;
    if (!this.diagnosticText) {
      let diagnosticText2 = document.createElement("pre");
      diagnosticText2.className = "webhost-scene__diagnostic", diagnosticText2.setAttribute("role", "status"), Object.assign(diagnosticText2.style, {
        position: "absolute",
        inset: "auto 0 0",
        zIndex: "5",
        boxSizing: "border-box",
        margin: "0",
        padding: "8px",
        maxHeight: "50%",
        overflow: "auto",
        whiteSpace: "pre-wrap",
        font: "12px/1.4 system-ui, sans-serif",
        color: "#fff",
        background: "#402020"
      }), this.diagnosticText = diagnosticText2, this.terminalMount.appendChild(diagnosticText2);
    }
    this.diagnosticText.textContent = `${this.diagnosticText.textContent ?? ""}${text}`.slice(-maximumDiagnosticText);
  }
  notifyRuntimeIssue(issue, raisedByPage) {
    if (this.disposed)
      return;
    if (issue.severity === "error")
      console.error(issue.description);
    else
      console.warn(issue.description);
    let line = `${issue.description}
`;
    if (raisedByPage)
      this.writeOutput(line);
    else
      this.showInDebugBuild(line);
  }
  showInDebugBuild(text) {
    if (this.debugBuild)
      this.writeOutput(text);
    else if (this.debugBuild === void 0)
      this.issuesBeforeFirstFrame = (this.issuesBeforeFirstFrame + text).slice(-maximumDiagnosticText);
  }
  learnBuild(frame) {
    if (this.debugBuild !== void 0)
      return;
    this.debugBuild = frame.debugBuild === !0;
    let text = this.issuesBeforeFirstFrame;
    if (this.issuesBeforeFirstFrame = "", text && this.debugBuild)
      this.writeOutput(text);
  }
  writeError(text) {
    if (this.disposed)
      return;
    console.error(text.trimEnd());
    let other = "";
    for (let line of text.match(/[^\n]*\n|[^\n]+$/g) ?? [])
      if (runLogLine.test(line))
        this.showInDebugBuild(line);
      else
        other += line;
    if (other)
      this.writeOutput(other);
  }
  recordFrameDiagnostic(diagnostic) {
    this.onFrameDiagnostic?.(diagnostic);
  }
  async writeClipboard(text) {
    let clipboard2 = globalThis.navigator?.clipboard;
    if (!clipboard2?.writeText)
      return;
    try {
      await clipboard2.writeText(text);
    } catch {}
  }
  sendInput(chunk) {
    this.onInput(chunk);
  }
  dispose() {
    if (this.cancelGeometryPointer(), this.disposed = !0, this.finishGeometryWait(), this.geometryRefreshHandle !== void 0)
      globalThis.cancelAnimationFrame?.(this.geometryRefreshHandle);
    this.geometry?.dispose(), this.paintScheduler.dispose(), this.painter.dispose(), this.focusOverlay?.dispose(), this.editing.reset(), this.accessibilityTree?.dispose(), this.accessibilityTree = void 0, this.detachInputHandlers?.(), this.detachPointerParadigmObserver?.(), this.resizeObserver?.disconnect(), this.detachMetricObservers?.(), this.element.remove();
  }
  sendPointerCapabilitiesIfChanged(supportsScrollPanning) {
    if (this.lastSentPointerCapabilities === supportsScrollPanning)
      return;
    this.lastSentPointerCapabilities = supportsScrollPanning, this.bridge?.updatePointerCapabilities?.(supportsScrollPanning);
  }
  installPointerParadigmObserver() {
    let query = coarsePointerQuery();
    if (!query?.addEventListener)
      return;
    let handleChange = (event) => {
      this.sendPointerCapabilitiesIfChanged(event.matches);
    };
    query.addEventListener("change", handleChange), this.detachPointerParadigmObserver = () => {
      query.removeEventListener?.("change", handleChange);
    };
  }
  presentSurface(frame, recoveredImagePayloadIds) {
    if (this.disposed)
      return;
    if (this.learnBuild(frame), this.geometry) {
      if (this.geometrySession.observe(frame), this.sendGeometryIfNeeded(), !this.geometrySession.negotiated && frame.viewportRevision === void 0)
        this.currentFrame = frame;
    } else if (frame.viewportRevision === void 0)
      this.currentFrame = frame, this.columns = Math.max(1, Math.round(frame.width)), this.rows = Math.max(1, Math.round(frame.height));
    this.paintScheduler.present(frame, recoveredImagePayloadIds);
  }
  get preferredGridSize() {
    let frame = this.currentFrame;
    if (frame?.preferredGridWidth === void 0 || frame.preferredGridHeight === void 0)
      return;
    return {
      width: frame.preferredGridWidth,
      height: frame.preferredGridHeight
    };
  }
  get focusIndicator() {
    let indicator = this.currentFrame?.focusIndicator;
    if (!indicator)
      return;
    return {
      ...indicator,
      semantics: normalizeSemantics(indicator.semantics)
    };
  }
  linkTarget(location) {
    return linkTargetAt(this.currentFrame?.links, this.currentFrame?.linkTargets, location);
  }
  openHyperlink(url) {
    if (this.onOpenHyperlink) {
      this.onOpenHyperlink(url);
      return;
    }
    if (!/^https?:/i.test(url))
      return;
    window.open(url, "_blank", "noopener,noreferrer");
  }
  applyStyle(style) {
    if (applyWebHostTerminalStyle(this.element, style), this.element.style.boxSizing = "border-box", this.sceneFrame === "resizable")
      this.element.style.width = "80%", this.element.style.height = "80%", this.element.style.maxWidth = "100%", this.element.style.maxHeight = "100%", this.element.style.resize = "both", this.element.style.flex = "0 0 auto";
    else
      this.element.style.width = "100%", this.element.style.height = "100%";
    if (this.element.style.minWidth = "0", this.element.style.minHeight = "0", this.element.style.padding = "0.75rem", this.element.style.borderRadius = "16px", this.element.style.boxShadow = "0 20px 50px rgba(0, 0, 0, 0.28)", this.element.style.overflow = "hidden", this.element.style.gap = "0.5rem", this.element.style.gridTemplateRows = "auto minmax(0, 1fr)", this.terminalMount.style.position = "relative", this.terminalMount.style.gridRow = "2", this.terminalMount.style.boxSizing = "border-box", this.terminalMount.style.width = "100%", this.sceneFrame === "resizable")
      this.terminalMount.style.height = "auto", this.terminalMount.style.alignSelf = "stretch";
    else
      this.terminalMount.style.height = "100%";
    if (this.terminalMount.style.minWidth = "0", this.terminalMount.style.minHeight = "0", this.terminalMount.style.overflow = "hidden", this.terminalMount.style.overscrollBehavior = this.wheelMode === "capture" ? "contain" : "auto", this.terminalMount.style.outline = "none", this.terminalMount.style.background = webTUITerminalBackgroundColor(this.currentStyle), this.canvas)
      this.canvas.style.display = "block", this.canvas.style.width = "100%", this.canvas.style.height = "100%";
  }
  applyVisibility() {
    this.element.hidden = !this.isVisible, this.element.style.setProperty("display", this.isVisible ? "grid" : "none", "important");
  }
  installResizeObserver() {
    let refresh = () => {
      if (this.geometry) {
        this.refreshGeometry();
        return;
      }
      this.resizeToMount();
    };
    if (typeof ResizeObserver < "u") {
      if (this.resizeObserver = new ResizeObserver(refresh), this.resizeObserver.observe(this.terminalMount), this.geometry)
        this.resizeObserver.observe(this.embeddingMount);
      if (this.geometry)
        this.resizeObserver.observe(this.geometry.probe.element);
    }
    let fonts = document.fonts, userStyleObserver = this.geometry && typeof MutationObserver < "u" ? new MutationObserver(refresh) : void 0;
    if (userStyleObserver) {
      userStyleObserver.observe(document.head, {
        childList: !0,
        subtree: !0,
        characterData: !0,
        attributes: !0
      });
      for (let node = this.embeddingMount;node; node = node.parentElement)
        userStyleObserver.observe(node, {
          attributes: !0,
          attributeFilter: ["style", "class"]
        });
    }
    fonts?.addEventListener?.("loadingdone", refresh), fonts?.addEventListener?.("loadingerror", refresh), globalThis.window?.addEventListener?.("resize", refresh), globalThis.window?.visualViewport?.addEventListener("resize", refresh);
    let dpr, watchDpr = () => {
      dpr?.removeEventListener?.("change", changedDpr), dpr = globalThis.matchMedia?.(`(resolution: ${globalThis.devicePixelRatio || 1}dppx)`), dpr?.addEventListener?.("change", changedDpr);
    }, changedDpr = () => {
      watchDpr(), refresh();
    };
    watchDpr();
    let preferences = [
      "(forced-colors: active)",
      "(prefers-color-scheme: dark)",
      "(prefers-reduced-motion: reduce)",
      "(prefers-reduced-transparency: reduce)",
      "(prefers-contrast: more)",
      "(prefers-contrast: less)"
    ].map((query) => globalThis.matchMedia?.(query)).filter((query) => query !== void 0), preferenceChanged = () => {
      this.applyStyle(this.currentStyle), this.bridge?.updateRenderStyle?.(this.currentStyle), refresh(), this.paintScheduler.requestRepaint();
    };
    for (let query of preferences)
      query.addEventListener?.("change", preferenceChanged);
    this.detachMetricObservers = () => {
      userStyleObserver?.disconnect();
      for (let query of preferences)
        query.removeEventListener?.("change", preferenceChanged);
      fonts?.removeEventListener?.("loadingdone", refresh), fonts?.removeEventListener?.("loadingerror", refresh), globalThis.window?.removeEventListener?.("resize", refresh), globalThis.window?.visualViewport?.removeEventListener("resize", refresh), dpr?.removeEventListener?.("change", changedDpr);
    };
  }
  installInputHandlers() {
    let handleKeyDown = (event) => {
      if (this.awaitingConnectionFrame || event.defaultPrevented || event.cancelable === !1 || event.isComposing || event.key === "Enter" && event.keyCode === 229)
        return;
      if (this.editing.key(event, void 0, !0))
        return;
      if (event.metaKey || event.key === "Tab" && (event.altKey || event.ctrlKey))
        return;
      if (event.key === "Tab" && this.accessibilityTree?.hasInteractiveControls) {
        if (this.accessibilityTree.advanceFocus(event.shiftKey))
          event.preventDefault(), event.stopPropagation();
        return;
      }
      if (this.editing.negotiated)
        return;
      let message = this.inputEncoder.encodeKey(event);
      if (!message)
        return;
      this.onInput(message), event.preventDefault();
    }, handlePaste = (event) => {
      if (this.editing.editor && this.editing.clipboard.capturePaste(event)) {
        event.preventDefault();
        return;
      }
      let text = event.clipboardData?.getData("text/plain") ?? "";
      if (!text)
        return;
      if (this.editing.editor)
        this.editing.paste(text);
      else
        this.onInput(this.inputEncoder.encodePaste(text));
      event.preventDefault();
    }, dropTarget = (event) => {
      if (!this.editing.negotiated || !event.dataTransfer?.types.includes("text/plain"))
        return;
      let location = this.cellLocation(event);
      if (!location)
        return;
      let node = this.accessibilityTree?.textInputAt(location.x, location.y);
      if (!node?.actionTarget)
        return;
      if (event.preventDefault(), node.role === "secureField" || !node.actions?.includes("editText") || node.properties?.readOnly || this.editing.panelActive) {
        event.dataTransfer.dropEffect = "none";
        return;
      }
      return event.dataTransfer.dropEffect = "copy", {
        node,
        location
      };
    }, handleDrop = (event) => {
      let hit = dropTarget(event), text = event.dataTransfer?.getData("text/plain");
      if (!hit?.node.actionTarget || !text)
        return;
      this.accessibilityTree?.focusTextInput(hit.node), this.editing.drop(hit.node.actionTarget, text, hit.location.x, hit.location.y);
    }, adjustTouchHandle = (location) => {
      let shift = this.touchHandleShift;
      if (!shift || !location)
        return location;
      return {
        x: location.x + shift.x,
        y: location.y + shift.y
      };
    }, handlePointerDown = (event) => {
      if (event.metaKey && !this.editing.negotiated) {
        this.canceledPointerId = event.pointerId;
        return;
      }
      if (event.pointerType === "touch" || event.pointerType === "mouse")
        this.sendPointerCapabilitiesIfChanged(event.pointerType === "touch");
      if (event.pointerType === "touch" && event.isPrimary === !1) {
        this.cancelGeometryPointer();
        return;
      }
      let raw = this.cellLocation(event);
      if (!raw)
        return;
      let touch = event.pointerType === "touch", metrics = this.pointerMetrics();
      this.touchHandleShift = touch ? this.focusOverlay?.touchHandleOffset(raw, metrics.cellWidth, metrics.cellHeight) : void 0, this.focusOverlay?.setTouchInput(touch);
      let location = adjustTouchHandle(raw) ?? raw, directions = this.touchHandleShift ? {
        up: !0,
        down: !0,
        left: !0,
        right: !0
      } : touch ? touchPanDirections(this.currentFrame, location) : void 0;
      this.touchPan = directions ? {
        clientX: event.clientX,
        clientY: event.clientY,
        directions
      } : void 0, this.canceledPointerId = void 0;
      let button = this.inputEncoder.pointerButton(event.button);
      this.activePointerButton = button, this.hasCapturedPointer = !0, this.capturedPointerId = event.pointerId, this.capturedPointerLocation = location, this.capturedPointerRevision = this.pointerRevision, this.capturedViewportRevision = this.pointerViewportRevision, this.pointerDownLinkTarget = button === "primary" ? this.linkTarget(location) : void 0;
      let editor = this.editing.negotiated ? this.accessibilityTree?.textInputAt(location.x, location.y) : void 0;
      if (this.editing.panelActive)
        this.editing.clipboard.beginAction(event);
      if (editor)
        this.accessibilityTree?.focusTextInput(editor);
      else
        this.terminalMount.focus?.({ preventScroll: !0 });
      this.terminalMount.setPointerCapture?.(event.pointerId), this.editing.pointerDown(this.inputEncoder.encodePointerDown(location, button, event, this.pointerRevision, this.pointerViewportRevision), this.currentFrame, location.x, location.y), event.preventDefault();
    }, handleTouchMove = (event) => {
      let pan = this.touchPan;
      if (!pan || event.touches.length !== 1 || !event.cancelable)
        return;
      let touch = event.touches[0];
      if (!touch)
        return;
      if (pan.claimed === void 0) {
        let dx = touch.clientX - pan.clientX, dy = touch.clientY - pan.clientY;
        if (dx === 0 && dy === 0)
          return;
        pan.claimed = Math.abs(dx) > Math.abs(dy) ? dx < 0 ? pan.directions.left : pan.directions.right : dy < 0 ? pan.directions.up : pan.directions.down;
      }
      if (pan.claimed)
        event.preventDefault();
    }, handlePointerUp = (event) => {
      if (event.metaKey && !this.editing.negotiated) {
        this.cancelGeometryPointer();
        return;
      }
      if (event.pointerType === "touch" && event.isPrimary === !1)
        return;
      if (this.touchPan = void 0, event.pointerId === this.canceledPointerId) {
        this.canceledPointerId = void 0;
        return;
      }
      let location = this.hasCapturedPointer ? adjustTouchHandle(this.rawCellLocation(event)) : this.cellLocation(event);
      this.touchHandleShift = void 0, this.hasCapturedPointer = !1, this.capturedPointerId = void 0, this.capturedPointerLocation = void 0, this.capturedPointerRevision = void 0, this.capturedViewportRevision = void 0, this.terminalMount.releasePointerCapture?.(event.pointerId);
      let downLinkTarget = this.pointerDownLinkTarget;
      if (this.pointerDownLinkTarget = void 0, !location)
        return;
      if (this.editing.panelActive)
        this.editing.clipboard.beginAction(event);
      let button = this.inputEncoder.pointerButton(event.button) ?? this.activePointerButton;
      if (this.editing.pointerEnd(this.inputEncoder.encodePointerUp(location, button, event, this.pointerRevision, this.pointerViewportRevision)), downLinkTarget !== void 0 && this.linkTarget(location) === downLinkTarget)
        this.openHyperlink(downLinkTarget);
      event.preventDefault();
    }, handlePointerMove = (event) => {
      if (event.metaKey && !this.editing.negotiated)
        return;
      if (event.pointerType === "touch" && event.isPrimary === !1)
        return;
      if (event.pointerId === this.canceledPointerId) {
        if (event.buttons)
          return;
        this.canceledPointerId = void 0;
      }
      let location = event.buttons && this.hasCapturedPointer ? adjustTouchHandle(this.rawCellLocation(event)) : this.cellLocation(event);
      if (!location)
        return;
      if (!this.hasCapturedPointer)
        this.terminalMount.style.cursor = this.linkTarget(location) !== void 0 ? "pointer" : "";
      this.editing.pointerMove(this.inputEncoder.encodePointerMove(location, this.activePointerButton, event, this.pointerRevision, this.pointerViewportRevision));
    }, forwardWheel = (event) => {
      if (this.wheelMode === "passive" || event.ctrlKey || event.metaKey)
        return !1;
      let location = this.cellLocation(event);
      if (!location)
        return !1;
      if (this.wheelMode === "chain" && !wheelTargetCanScroll(this.currentFrame?.scrollRegions, location, event.deltaX, event.deltaY))
        return !1;
      let record = this.inputEncoder.encodeWheel(location, event, this.pointerMetrics(), this.pointerRevision, this.pointerViewportRevision);
      if (record)
        this.onInput(record);
      return event.preventDefault(), !0;
    }, handleWheel = (event) => {
      if (!forwardWheel(event))
        this.inputEncoder.observeUnforwardedWheel(event);
    }, cancelPointer = (event) => {
      if (event.pointerId === this.capturedPointerId)
        this.cancelGeometryPointer();
    }, handleContextMenu = (event) => {
      if (!event.cancelable || !this.editing.negotiated)
        return;
      let location = this.cellLocation(event);
      if (!location)
        return;
      let hit = this.accessibilityTree?.textInputAt(location.x, location.y);
      if (hit && hit.role !== "secureField")
        event.preventDefault();
    }, blurPointer = () => this.cancelGeometryPointer();
    globalThis.window?.addEventListener?.("blur", blurPointer), this.terminalMount.addEventListener("pointercancel", cancelPointer), this.terminalMount.addEventListener("lostpointercapture", cancelPointer), this.terminalMount.addEventListener("keydown", handleKeyDown), this.terminalMount.addEventListener("paste", handlePaste), this.terminalMount.addEventListener("dragover", dropTarget), this.terminalMount.addEventListener("drop", handleDrop), this.terminalMount.addEventListener("contextmenu", handleContextMenu), this.terminalMount.addEventListener("pointerdown", handlePointerDown), this.terminalMount.addEventListener("pointerup", handlePointerUp), this.terminalMount.addEventListener("pointermove", handlePointerMove);
    let listeningForPans = !1;
    this.syncTouchMoveListener = (frame) => {
      let needed = !!this.touchPan || !!frame?.editingInputV2?.selectionRects?.length || !!frame?.dragRegions?.length || !!frame?.scrollRegions?.some(({ rect: rect2, content }) => content[0] > rect2[2] || content[1] > rect2[3]);
      if (needed === listeningForPans)
        return;
      if (listeningForPans = needed, needed)
        this.terminalMount.addEventListener("touchmove", handleTouchMove, { passive: !1 });
      else
        this.terminalMount.removeEventListener("touchmove", handleTouchMove);
    }, this.terminalMount.addEventListener("wheel", handleWheel, { passive: !1 }), this.detachInputHandlers = () => {
      globalThis.window?.removeEventListener?.("blur", blurPointer), this.terminalMount.removeEventListener("pointercancel", cancelPointer), this.terminalMount.removeEventListener("lostpointercapture", cancelPointer), this.terminalMount.removeEventListener("keydown", handleKeyDown), this.terminalMount.removeEventListener("paste", handlePaste), this.terminalMount.removeEventListener("dragover", dropTarget), this.terminalMount.removeEventListener("drop", handleDrop), this.terminalMount.removeEventListener("contextmenu", handleContextMenu), this.terminalMount.removeEventListener("pointerdown", handlePointerDown), this.terminalMount.removeEventListener("pointerup", handlePointerUp), this.terminalMount.removeEventListener("pointermove", handlePointerMove), this.syncTouchMoveListener = void 0, this.terminalMount.removeEventListener("touchmove", handleTouchMove), this.terminalMount.removeEventListener("wheel", handleWheel);
    };
  }
  resizeToMount() {
    if (this.disposed)
      return;
    if (this.geometry) {
      let snapshot;
      this.geometryMeasurable = !1;
      try {
        snapshot = this.geometry.measure(this.currentStyle);
      } catch (error) {
        let message = error instanceof Error ? error.message : String(error);
        if (message !== this.geometryDiagnostic)
          this.writeOutput(`${message}
`);
        this.geometryDiagnostic = message;
      }
      if (!snapshot) {
        this.cancelGeometryPointer(), this.paintScheduler.setHeld(!0);
        return;
      }
      let previous = this.geometry.presented, userTypographyChanged = previous && this.currentFrame && (previous.cellWidth !== snapshot.cellWidth || previous.cellHeight !== snapshot.cellHeight || previous.baseline !== snapshot.baseline || previous.fontSize !== snapshot.fontSize);
      this.cellWidth = snapshot.cellWidth, this.cellHeight = snapshot.cellHeight, this.columns = snapshot.columns, this.rows = snapshot.rows, this.surfaceCSSWidth = snapshot.content.width, this.surfaceCSSHeight = snapshot.content.height;
      try {
        if (this.geometry.presented?.revision !== snapshot.revision)
          this.cancelGeometryPointer();
        this.geometrySession.request(snapshot);
      } catch (error) {
        this.writeOutput(`${String(error)}
`), this.paintScheduler.setHeld(!0);
        return;
      }
      if (this.geometryMeasurable = !0, snapshot.bounded && this.geometryDiagnostic !== "bounded")
        this.writeOutput(`Viewport exceeds the supported grid; showing a bounded viewport.
`), this.geometryDiagnostic = "bounded";
      else if (!snapshot.bounded)
        this.geometryDiagnostic = void 0;
      if (this.geometrySession.negotiated)
        this.sendGeometryIfNeeded();
      else
        this.sendResizeIfNeeded();
      if (this.paintScheduler.setHeld(!1), userTypographyChanged && this.geometrySession.negotiated && !this.geometrySession.canPresent(this.currentFrame)) {
        this.reprojecting = !0;
        try {
          this.paintScheduler.reprojectVisible();
        } finally {
          this.reprojecting = !1;
        }
      }
      this.paintScheduler.repaintNow();
      return;
    }
    this.measureCells();
    let rect2 = this.terminalMount.getBoundingClientRect?.(), width = this.terminalMount.clientWidth || (rect2?.width && rect2.width > 0 ? rect2.width : this.columns * this.cellWidth), height = this.terminalMount.clientHeight || (rect2?.height && rect2.height > 0 ? rect2.height : this.rows * this.cellHeight);
    this.surfaceCSSWidth = width, this.surfaceCSSHeight = height;
    let nextColumns = Math.max(1, Math.floor(width / this.cellWidth)), nextRows = Math.max(1, Math.floor(height / this.cellHeight));
    this.columns = nextColumns, this.rows = nextRows, this.sendResizeIfNeeded(), this.paintScheduler.repaintNow();
  }
  sendResizeIfNeeded() {
    let current = {
      columns: this.columns,
      rows: this.rows,
      cellWidth: this.cellWidth,
      cellHeight: this.cellHeight
    };
    if (this.lastSentResize && this.lastSentResize.columns === current.columns && this.lastSentResize.rows === current.rows && this.lastSentResize.cellWidth === current.cellWidth && this.lastSentResize.cellHeight === current.cellHeight)
      return;
    this.lastSentResize = current, this.bridge?.resize(current.columns, current.rows, current.cellWidth, current.cellHeight);
  }
  cancelGeometryPointer() {
    this.touchPan = void 0, this.touchHandleShift = void 0;
    let id = this.capturedPointerId, location = this.capturedPointerLocation, revision = this.capturedPointerRevision, viewportRevision = this.capturedViewportRevision;
    if (this.capturedPointerId = void 0, this.capturedPointerLocation = void 0, this.capturedPointerRevision = void 0, this.capturedViewportRevision = void 0, this.hasCapturedPointer = !1, this.pointerDownLinkTarget = void 0, id !== void 0) {
      if (this.canceledPointerId = id, location)
        this.editing.pointerEnd(this.inputEncoder.encodePointerCancel(location, revision, viewportRevision, id), !0);
      if (this.terminalMount.hasPointerCapture?.(id))
        this.terminalMount.releasePointerCapture?.(id);
    }
  }
  finishGeometryWait() {
    if (this.geometryWaitTimer !== void 0)
      clearTimeout(this.geometryWaitTimer);
    this.geometryWaitTimer = void 0, this.terminalMount.removeAttribute("data-geometry-pending");
  }
  sendGeometryIfNeeded() {
    let request = this.geometrySession.takeRequest();
    if (!request)
      return;
    if (this.terminalMount.setAttribute("aria-busy", "true"), this.terminalMount.setAttribute("data-geometry-pending", String(request.revision)), this.geometryWaitTimer === void 0)
      this.geometryWaitTimer = setTimeout(() => {
        if (this.geometryWaitTimer = void 0, !this.disposed && this.terminalMount.getAttribute("data-geometry-pending"))
          this.writeOutput(`Waiting for the app to finish layout for the requested display geometry.
`);
      }, 1000);
    this.onInput(encodeGeometryControlMessage(request));
  }
  resizeSurface() {
    let gridCSSWidth = Math.max(1, this.columns * this.cellWidth), gridCSSHeight = Math.max(1, this.rows * this.cellHeight);
    if (!this.canvas)
      return !1;
    let scale = globalThis.window?.devicePixelRatio || 1, bounded = boundedCanvasSize(Math.max(1, this.surfaceCSSWidth ?? gridCSSWidth), Math.max(1, this.surfaceCSSHeight ?? gridCSSHeight), scale), { width, height } = bounded, scaleChanged = this.canvasScale !== bounded.scale;
    this.canvasScale = bounded.scale;
    let styleWidth = "100%", styleHeight = "100%";
    if (this.canvas.width === width && this.canvas.height === height && this.canvas.style.width === styleWidth && this.canvas.style.height === styleHeight && !scaleChanged)
      return !1;
    return this.canvas.width = width, this.canvas.height = height, this.canvas.style.width = styleWidth, this.canvas.style.height = styleHeight, !0;
  }
  measureCells() {
    if (this.geometry)
      return;
    let context = (this.canvas ?? document.createElement("canvas")).getContext?.("2d");
    if (!context) {
      this.cellWidth = Math.max(1, Math.round(this.currentStyle.fontSize * 0.62)), this.cellHeight = Math.max(1, Math.round(this.currentStyle.fontSize * 1.35));
      return;
    }
    context.font = fontForStyle(this.currentStyle), this.cellWidth = Math.max(1, Math.ceil(context.measureText("W").width)), this.cellHeight = Math.max(1, Math.ceil(this.currentStyle.fontSize * 1.35));
  }
  paint(request) {
    if (request.frame)
      this.awaitingConnectionFrame = !1;
    if (this.paintedViewportRevision !== request.frame?.viewportRevision)
      this.cancelGeometryPointer();
    if (this.paintedViewportRevision = request.frame?.viewportRevision, this.paintedGeometryRevision = request.frame?.geometryRevision, !this.geometry && request.frame)
      this.currentFrame = request.frame, this.columns = Math.max(1, Math.round(request.frame.width)), this.rows = Math.max(1, Math.round(request.frame.height));
    if (this.geometry?.pending) {
      let pending = this.geometry.pending;
      if (!this.reprojecting)
        this.geometrySession.didPresent(request.frame);
      this.currentFrame = request.frame;
      let snapshot = Object.freeze({
        ...pending,
        sourceRevision: request.frame?.geometryRevision,
        projected: this.reprojecting || void 0,
        columns: request.frame?.width ?? pending.columns,
        rows: request.frame?.height ?? pending.rows
      });
      if (this.geometry.present(snapshot), this.cellWidth = snapshot.cellWidth, this.cellHeight = snapshot.cellHeight, this.columns = Math.max(1, snapshot.columns), this.rows = Math.max(1, snapshot.rows), this.accessibilityTree)
        Object.assign(this.accessibilityTree.element.style, {
          inset: "auto",
          left: `${snapshot.content.offsetX}px`,
          top: `${snapshot.content.offsetY}px`,
          width: `${snapshot.content.width}px`,
          height: `${snapshot.content.height}px`
        });
    }
    let resized = this.resizeSurface();
    if (this.painter.paint(this.surfaceMetrics(), request.frame, resized ? void 0 : request.damage, request.recoveredImagePayloadIds), this.syncTouchMoveListener?.(request.frame), this.onSurfacePainted?.({
      frame: request.frame,
      paintedAt: performance.now(),
      coalescedFrameCount: request.coalescedFrameCount
    }), this.syncAccessibilityTree(request.frame, request.accessibilityAnnouncements), this.focusOverlay?.present(request.frame, this.surfaceMetrics(), this.geometry?.presented?.content.offsetX, this.geometry?.presented?.content.offsetY), this.geometry && !this.reprojecting)
      this.finishGeometryWait(), this.terminalMount.removeAttribute("aria-busy");
  }
  syncAccessibilityTree(frame, announcements) {
    let tree = this.accessibilityTree;
    if (!tree || !frame)
      return;
    this.editing.present(frame), this.inputEncoder.editingInputV2 = this.editing.negotiated;
    let showEdit = this.editing.canPresentPanel;
    if (this.editButton.hidden && this.editing.negotiated && (showEdit || frame.accessibilityTree?.some((node) => !node.hidden && node.isEnabled !== !1 && (node.role === "textEditor" || node.role === "textField"))))
      this.editButton.hidden = !1;
    this.editButton.style.visibility = showEdit ? "" : "hidden", tree.present(frame.accessibilityTree ?? [], {
      cellWidth: this.cellWidth,
      cellHeight: this.cellHeight
    }, [...announcements], {
      synchronizeFocus: this.synchronizeAccessibilityFocus,
      epoch: frame.epoch,
      actionResponse: frame.accessibilityActionResponse,
      focusRequest: frame.accessibilityFocusRequest
    });
  }
  surfaceMetrics() {
    return {
      columns: this.columns,
      rows: this.rows,
      cellWidth: this.cellWidth,
      cellHeight: this.cellHeight,
      pixelScale: this.canvasScale,
      style: this.geometry?.presented ? {
        ...this.currentStyle,
        fontSize: this.geometry.presented.fontSize,
        fontFamily: this.geometry.presented.fontIdentity
      } : this.currentStyle
    };
  }
  pointerMetrics() {
    let presented = this.geometry?.presented;
    return {
      rect: this.canvas?.getBoundingClientRect?.() ?? this.terminalMount.getBoundingClientRect?.(),
      cellWidth: presented ? presented.cellWidth * presented.content.scaleX : this.cellWidth,
      cellHeight: presented ? presented.cellHeight * presented.content.scaleY : this.cellHeight,
      columns: presented?.columns ?? this.columns,
      rows: presented?.rows ?? this.rows
    };
  }
  refreshGeometry() {
    if (this.disposed || this.geometryRefreshHandle !== void 0)
      return;
    if (!globalThis.requestAnimationFrame) {
      this.resizeToMount();
      return;
    }
    this.geometryRefreshHandle = requestAnimationFrame(() => {
      this.geometryRefreshHandle = void 0, this.resizeToMount();
    });
  }
  get geometrySnapshot() {
    return this.geometry?.presented;
  }
  cellLocation(event) {
    if (this.awaitingConnectionFrame)
      return;
    if (this.geometry && (!this.geometryMeasurable || !this.geometrySession.allowsPointer))
      return;
    return cellLocationForEvent(event, this.pointerMetrics());
  }
  rawCellLocation(event) {
    if (this.awaitingConnectionFrame)
      return;
    if (this.geometry && (!this.geometryMeasurable || !this.geometrySession.allowsPointer))
      return;
    return rawCellLocationForEvent(event, this.pointerMetrics());
  }
};

// dist/src/WebSocketSceneBridge.js
var socketOpenState = 1, normalClosureCode = 1000, textEncoder2 = /* @__PURE__ */ new TextEncoder;
function defaultReconnectDelayMilliseconds(attempt) {
  return Math.min(250 * 2 ** (attempt - 1), 8000);
}
var WebSocketSceneBridge = class {
  url;
  socket;
  createSocket;
  reconnectDelayMilliseconds;
  decoder = new WebHostOutputDecoder;
  receiveGeneration = 0;
  receiveTail = Promise.resolve();
  pendingReceives = 0;
  pendingReceiveBytes = 0;
  queuedInput = [];
  queuedOutput = [];
  sink;
  disposed = !1;
  resourceFailure;
  queuedOutputBytes = 0;
  reconnectAttempts = 0;
  reconnectTimer;
  lastRenderStyleMessage;
  lastResizeMessage;
  lastPointerCapabilitiesMessage;
  handleOpen = () => {
    this.reconnectAttempts = 0, this.flushQueuedInput();
  };
  handleMessage = (event) => {
    let generation = this.receiveGeneration, message = event.data, bytes = typeof message === "string" ? message.length * 3 : message instanceof Blob ? message.size : message instanceof ArrayBuffer || ArrayBuffer.isView(message) ? message.byteLength : 0, retainedBytes = Math.min(bytes, HOST_WIRE_MAX_RECORD_BYTES * 2);
    if (this.pendingReceives >= 32 || this.pendingReceiveBytes + retainedBytes > HOST_WIRE_MAX_RECORD_BYTES * 4) {
      this.socket.close(1009, "WebHost receive backlog exceeded"), this.resetReceiveSession();
      return;
    }
    this.pendingReceives++, this.pendingReceiveBytes += retainedBytes, this.receiveTail = this.receiveTail.then(() => this.receive(message, generation)).catch(() => {
      if (!this.disposed && generation === this.receiveGeneration)
        this.deliver(this.decoder.rejectOversizedMessage()), this.sendPendingResyncRequests();
    }).finally(() => {
      if (generation === this.receiveGeneration)
        this.pendingReceives--, this.pendingReceiveBytes -= retainedBytes;
    });
  };
  handleClose = (event) => {
    if (this.resetReceiveSession(), this.disposed || event.code === normalClosureCode)
      return;
    this.queuedInput.length = 0, this.scheduleReconnect();
  };
  handleError = () => {};
  constructor(options) {
    this.url = webSocketSceneURL(options), this.createSocket = options.webSocketFactory ?? defaultWebSocketFactory, this.reconnectDelayMilliseconds = options.reconnectDelayMilliseconds ?? defaultReconnectDelayMilliseconds, this.socket = this.createSocket(this.url), this.attachSocket(this.socket), this.sendInput(encodeCapabilitiesControlMessage());
  }
  bindOutput(sink) {
    if (this.sink = sink, this.resourceFailure)
      sink.writeError?.(this.resourceFailure);
    this.queuedOutputBytes = 0;
    while (this.queuedOutput.length > 0)
      this.deliver(this.queuedOutput.shift());
  }
  resize(columns, rows, cellWidth, cellHeight) {
    let message = encodeResizeControlMessage(columns, rows, cellWidth, cellHeight);
    this.lastResizeMessage = message, this.sendInput(message);
  }
  updateRenderStyle(style) {
    let message = encodeRenderStyleControlMessage(style);
    this.lastRenderStyleMessage = message, this.sendInput(message);
  }
  updatePointerCapabilities(supportsScrollPanning) {
    let message = encodePointerCapabilitiesControlMessage(supportsScrollPanning);
    this.lastPointerCapabilitiesMessage = message, this.sendInput(message);
  }
  sendInput(chunk) {
    if (this.disposed)
      return;
    if (!this.admitsQueuedInput([chunk]))
      return;
    let copy = new Uint8Array(chunk);
    if (this.queuedInput.push(copy), this.socket.readyState === socketOpenState)
      this.flushQueuedInput();
  }
  requestImagePayloads(ids) {
    if (this.disposed)
      return [];
    let acceptedIds = this.decoder.requestImagePayloads(ids);
    return this.sendPendingResyncRequests(), acceptedIds;
  }
  dispose() {
    if (this.disposed)
      return;
    if (this.disposed = !0, this.resetReceiveSession(), this.reconnectTimer !== void 0)
      clearTimeout(this.reconnectTimer), this.reconnectTimer = void 0;
    this.detachSocket(this.socket), this.queuedInput.length = 0, this.queuedOutput.length = 0, this.queuedOutputBytes = 0, this.socket.close(1000, "WebHost scene disposed");
  }
  attachSocket(socket) {
    socket.binaryType = "arraybuffer", socket.addEventListener("open", this.handleOpen), socket.addEventListener("message", this.handleMessage), socket.addEventListener("close", this.handleClose), socket.addEventListener("error", this.handleError);
  }
  detachSocket(socket) {
    socket.removeEventListener("open", this.handleOpen), socket.removeEventListener("message", this.handleMessage), socket.removeEventListener("close", this.handleClose), socket.removeEventListener("error", this.handleError);
  }
  scheduleReconnect() {
    if (this.reconnectTimer !== void 0)
      return;
    this.reconnectAttempts += 1;
    let delay = Math.max(0, this.reconnectDelayMilliseconds(this.reconnectAttempts));
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = void 0, this.reconnect();
    }, delay);
  }
  reconnect() {
    if (this.disposed)
      return;
    this.detachSocket(this.socket);
    let socket;
    try {
      socket = this.createSocket(this.url);
    } catch {
      this.scheduleReconnect();
      return;
    }
    this.socket = socket, this.attachSocket(socket);
    let handshake = [encodeCapabilitiesControlMessage()];
    if (this.lastRenderStyleMessage)
      handshake.push(this.lastRenderStyleMessage);
    if (this.lastResizeMessage)
      handshake.push(this.lastResizeMessage);
    if (this.lastPointerCapabilitiesMessage)
      handshake.push(this.lastPointerCapabilitiesMessage);
    if (!this.admitsQueuedInput(handshake))
      return;
    if (this.queuedInput.unshift(...handshake.map((chunk) => new Uint8Array(chunk))), this.socket.readyState === socketOpenState)
      this.flushQueuedInput();
  }
  resetReceiveSession() {
    this.receiveGeneration++, this.receiveTail = Promise.resolve(), this.pendingReceives = 0, this.pendingReceiveBytes = 0, this.decoder = new WebHostOutputDecoder, this.queuedOutput.length = 0, this.queuedOutputBytes = 0, this.sink?.resetSurfaceSession?.();
  }
  async receive(message, generation) {
    if (this.disposed || generation !== this.receiveGeneration)
      return;
    let limit = HOST_WIRE_MAX_RECORD_BYTES * 2, oversized = typeof message === "string" ? !fitsUTF8(message, limit) : message instanceof ArrayBuffer || ArrayBuffer.isView(message) ? message.byteLength > limit : typeof Blob < "u" && message instanceof Blob ? message.size > limit : !1, bytes = await (oversized ? void 0 : bytesFromWebSocketMessage(message));
    if (this.disposed || generation !== this.receiveGeneration)
      return;
    if (oversized) {
      this.deliver(this.decoder.rejectOversizedMessage()), this.sendPendingResyncRequests();
      return;
    }
    if (!bytes)
      return;
    for (let record of this.decoder.feed(bytes))
      this.deliver(record);
    this.sendPendingResyncRequests();
  }
  deliver(record) {
    if (this.disposed)
      return;
    let sink = this.sink;
    if (!sink) {
      let bytes = JSON.stringify(record).length * 2;
      if (this.queuedOutput.length >= 256 || this.queuedOutputBytes + bytes > 16777216) {
        this.failResourceLimit(`WebHost stopped: unbound output exceeded 256 records or 16 MiB. Reload the scene to restart.
`);
        return;
      }
      this.queuedOutputBytes += bytes, this.queuedOutput.push(record);
      return;
    }
    switch (record.type) {
      case "surface":
        sink.presentSurface(record.frame, this.decoder.prepareToPresentSurface(record.frame));
        break;
      case "clipboard":
        sink.writeClipboard?.(record.text);
        break;
      case "runtimeIssue":
        sink.notifyRuntimeIssue?.(record.issue, record.raisedByPage);
        break;
      case "frameDiagnostic":
        sink.recordFrameDiagnostic?.(record.diagnostic);
        break;
      case "surfaceDropped":
        break;
      case "text":
        sink.writeOutput?.(record.text);
        break;
    }
  }
  flushQueuedInput() {
    if (this.disposed || this.socket.readyState !== socketOpenState)
      return;
    while (this.queuedInput.length > 0)
      try {
        this.socket.send(this.queuedInput[0]), this.queuedInput.shift();
      } catch {
        return;
      }
  }
  failResourceLimit(message) {
    if (this.disposed)
      return;
    this.resourceFailure = message, this.sink?.writeError?.(message), this.dispose();
  }
  admitsQueuedInput(chunks) {
    let bytes = [...this.queuedInput, ...chunks].reduce((total, item) => total + item.byteLength, 0);
    if (this.queuedInput.length + chunks.length <= 1024 && bytes <= 1048576)
      return !0;
    return this.failResourceLimit(`WebHost stopped: disconnected input exceeded 1,024 records or 1 MiB. Reload the scene to restart.
`), !1;
  }
  sendPendingResyncRequests() {
    while (!0) {
      let request = this.decoder.takeResyncRequest();
      if (!request)
        return;
      try {
        this.sendInput(encodeResyncControlMessage(request));
      } catch {
        this.decoder.resyncRequestDeliveryFailed(request);
        return;
      }
    }
  }
};
function webSocketSceneURL(options) {
  if (options.webSocketURL) {
    let explicit = new URL(String(options.webSocketURL), currentPageURL());
    return explicit.searchParams.set("token", options.token), explicit;
  }
  let url = new URL(String(options.baseURL ?? currentPageURL()), currentPageURL());
  return url.protocol = url.protocol === "https:" ? "wss:" : "ws:", url.pathname = `${url.pathname.endsWith("/") ? url.pathname.slice(0, -1) : url.pathname}/ws/scene/${encodeURIComponent(options.sceneId)}`, url.search = "", url.searchParams.set("token", options.token), url;
}
async function bytesFromWebSocketMessage(message) {
  if (typeof message === "string")
    return textEncoder2.encode(message);
  if (message instanceof Uint8Array)
    return message;
  if (message instanceof ArrayBuffer)
    return new Uint8Array(message);
  if (ArrayBuffer.isView(message))
    return new Uint8Array(message.buffer, message.byteOffset, message.byteLength);
  if (typeof Blob < "u" && message instanceof Blob)
    return new Uint8Array(await message.arrayBuffer());
}
function defaultWebSocketFactory(url) {
  if (typeof WebSocket > "u")
    throw Error("WebSocket is not available");
  return new WebSocket(url);
}
function currentPageURL() {
  return globalThis.location?.href ?? "http://127.0.0.1/";
}

// dist/src/wasi/SharedInputQueue.js
var sharedInputQueueDefaultCapacity = 65536;
function hydrateSharedInputQueue(buffers) {
  return {
    control: new Int32Array(buffers.controlBuffer),
    data: new Uint8Array(buffers.dataBuffer)
  };
}
var SharedInputQueueWriter = class {
  queue;
  writeChain = Promise.resolve();
  pendingWrites = 0;
  constructor(buffers) {
    this.queue = hydrateSharedInputQueue(buffers);
  }
  writeAsync(chunk, options = {}) {
    let bytes = normalizeChunk(chunk);
    if (bytes.length === 0)
      return Promise.resolve({ status: "written" });
    if (Atomics.load(this.queue.control, 2) !== 0)
      return Promise.resolve({
        status: "closed",
        bytesWritten: 0
      });
    if (this.pendingWrites === 0 && bytes.length <= this.availableCapacity())
      return this.writeSegment(bytes), Promise.resolve({ status: "written" });
    this.pendingWrites += 1;
    let attempt = this.writeChain.then(() => this.performChunkedWrite(bytes, options), () => this.performChunkedWrite(bytes, options));
    return this.writeChain = attempt, attempt.finally(() => {
      this.pendingWrites -= 1;
    });
  }
  async performChunkedWrite(bytes, options) {
    let now = options.now ?? (() => Date.now()), deadline = now() + Math.max(0, options.deadlineMilliseconds ?? 500), written = 0;
    while (written < bytes.length) {
      if (Atomics.load(this.queue.control, 2) !== 0)
        return {
          status: "closed",
          bytesWritten: written
        };
      let free = this.availableCapacity();
      if (free > 0) {
        let segment = Math.min(free, bytes.length - written);
        this.writeSegment(bytes.subarray(written, written + segment)), written += segment;
        continue;
      }
      let remainingBudget = deadline - now();
      if (remainingBudget <= 0)
        return {
          status: "partial",
          bytesWritten: written,
          bytesRemaining: bytes.length - written
        };
      await this.waitForCapacity(1, {
        timeoutMilliseconds: Math.min(50, remainingBudget),
        singleWait: !0
      });
    }
    return { status: "written" };
  }
  writeSegment(segment) {
    let length = this.queue.data.length, writeIndex = Atomics.load(this.queue.control, 1);
    writeToRingBuffer(this.queue.data, segment, writeIndex), Atomics.store(this.queue.control, 1, ringAdvance(writeIndex, segment.length, length)), Atomics.notify(this.queue.control, 1);
  }
  write(chunk) {
    if (Atomics.load(this.queue.control, 2) !== 0)
      return;
    let bytes = normalizeChunk(chunk);
    if (bytes.length === 0)
      return;
    let length = this.queue.data.length, readIndex = Atomics.load(this.queue.control, 0), writeIndex = Atomics.load(this.queue.control, 1), availableCapacity = length - ringUsed(readIndex, writeIndex, length);
    if (bytes.length > availableCapacity)
      throw Error(`Shared input queue overflow: cannot enqueue ${bytes.length} byte(s) into ${availableCapacity} byte(s) of free space.`);
    writeToRingBuffer(this.queue.data, bytes, writeIndex), Atomics.store(this.queue.control, 1, ringAdvance(writeIndex, bytes.length, length)), Atomics.notify(this.queue.control, 1);
  }
  availableCapacity() {
    let length = this.queue.data.length;
    return length - ringUsed(Atomics.load(this.queue.control, 0), Atomics.load(this.queue.control, 1), length);
  }
  async waitForCapacity(minimumBytes, options = {}) {
    let required = Math.max(0, Math.ceil(minimumBytes));
    if (required > this.queue.data.length)
      return !1;
    let timeout = options.timeoutMilliseconds ?? 50;
    while (!0) {
      let readIndex = Atomics.load(this.queue.control, 0);
      if (Atomics.load(this.queue.control, 2) !== 0)
        return !1;
      if (this.availableCapacity() >= required)
        return !0;
      if (typeof Atomics.waitAsync === "function") {
        let waiting = Atomics.waitAsync(this.queue.control, 0, readIndex, timeout);
        if (waiting.async)
          await waiting.value;
      } else
        await new Promise((resolve) => {
          setTimeout(resolve, 1);
        });
      if (options.singleWait)
        return this.availableCapacity() >= required;
    }
  }
  close() {
    Atomics.store(this.queue.control, 2, 1), Atomics.notify(this.queue.control, 1), Atomics.notify(this.queue.control, 0);
  }
};
function normalizeChunk(chunk) {
  return typeof chunk === "string" ? (/* @__PURE__ */ new TextEncoder()).encode(chunk) : new Uint8Array(chunk);
}
function ringUsed(readIndex, writeIndex, length) {
  let span = 2 * length;
  return ((writeIndex - readIndex) % span + span) % span;
}
function ringAdvance(index, delta, length) {
  return (index + delta) % (2 * length);
}
function writeToRingBuffer(buffer, chunk, startIndex) {
  let offset2 = startIndex % buffer.length, firstSegmentLength = Math.min(chunk.length, buffer.length - offset2);
  if (buffer.set(chunk.subarray(0, firstSegmentLength), offset2), firstSegmentLength < chunk.length)
    buffer.set(chunk.subarray(firstSegmentLength), 0);
}

// dist/src/wasi/StdIOPipeDelivery.js
var deliverChunk;
function provideStdIOPipeDelivery(deliver) {
  deliverChunk = deliver;
}
function deliverToStdIOPipe(pipe, chunk) {
  if (!deliverChunk)
    throw Error("StdIOPipe is not loaded");
  return deliverChunk(pipe, chunk);
}

// dist/src/wasi/StdIOPipe.js
var StdIOPipe = class {
  static {
    provideStdIOPipeDelivery((pipe, chunk) => pipe.writeChunk(chunk).delivered);
  }
  chunks = [];
  waiters = [];
  listeners = /* @__PURE__ */ new Set;
  consumer;
  closed = !1;
  get bufferedBytes() {
    return this.chunks.reduce((total, chunk) => total + chunk.byteLength, 0);
  }
  write(chunk) {
    let { delivered, observed } = this.writeChunk(chunk);
    return delivered && observed;
  }
  writeChunk(chunk) {
    if (this.closed)
      return {
        delivered: !1,
        observed: !0
      };
    let bytes = typeof chunk === "string" ? (/* @__PURE__ */ new TextEncoder()).encode(chunk) : new Uint8Array(chunk), delivered = !0, waiter = this.waiters.shift();
    if (waiter)
      waiter({
        done: !1,
        value: bytes
      });
    else {
      if (this.consumer && this.chunks.length > 0)
        this.offerQueued();
      if (!this.consumer)
        this.chunks.push(bytes);
      else if (this.chunks.length > 0)
        delivered = !1;
      else
        delivered = this.consumer(bytes) !== !1;
    }
    let observed = !0;
    for (let listener of this.listeners)
      if (listener(bytes) === !1)
        observed = !1;
    return {
      delivered,
      observed
    };
  }
  close() {
    if (this.closed)
      return;
    this.closed = !0;
    while (this.waiters.length > 0)
      this.waiters.shift()?.({
        done: !0,
        value: void 0
      });
  }
  async read() {
    if (this.consumer)
      throw Error("The pipe already has an exclusive consumer");
    let next = this.chunks.shift();
    if (next)
      return next;
    if (this.closed)
      return;
    return await new Promise((resolve) => {
      this.waiters.push((result) => resolve(result.done ? void 0 : result.value));
    });
  }
  subscribe(listener) {
    return this.listeners.add(listener), () => {
      this.listeners.delete(listener);
    };
  }
  consume(listener) {
    if (this.consumer || this.waiters.length > 0)
      throw Error("The pipe already has an exclusive consumer or pending read");
    return this.consumer = listener, this.offerQueued(), () => {
      if (this.consumer === listener)
        this.consumer = void 0;
    };
  }
  offerQueued() {
    let consumer = this.consumer;
    while (consumer && this.consumer === consumer) {
      let chunk = this.chunks.shift();
      if (!chunk)
        return;
      if (consumer(chunk) === !1) {
        this.chunks.unshift(chunk);
        return;
      }
    }
  }
  async* [Symbol.asyncIterator]() {
    while (!0) {
      let next = await this.read();
      if (!next)
        return;
      yield next;
    }
  }
};

// dist/src/wasi/WasmEngineCapabilities.js
function collectWasmEngineProbeSignals() {
  let probe = /* @__PURE__ */ Error("wasm-engine-probe"), wasm = globalThis.WebAssembly;
  return {
    errorStack: readProbe(() => typeof probe.stack === "string" ? probe.stack : "", ""),
    errorHasGeckoFileName: readProbe(() => ("fileName" in probe), !1),
    errorHasJSCSourceURL: readProbe(() => ("sourceURL" in probe), !1),
    wasmSuspendingType: readProbe(() => typeof wasm?.Suspending, "undefined"),
    wasmPromisingType: readProbe(() => typeof wasm?.promising, "undefined")
  };
}
function classifyWasmEngineFamily(signals) {
  let v8 = /^\s*at /m.test(signals.errorStack), atFrames = /^[^\n]*@/m.test(signals.errorStack), gecko = signals.errorHasGeckoFileName, jsc = signals.errorHasJSCSourceURL;
  if (Number(v8) + Number(gecko) + Number(jsc) > 1 || v8 && atFrames)
    return "unknown";
  if (v8)
    return "v8";
  if (gecko)
    return "gecko";
  if (jsc)
    return "jsc";
  return "unknown";
}
function resolveWasmEngineCapabilities(signals = collectWasmEngineProbeSignals()) {
  let engine = classifyWasmEngineFamily(signals);
  return {
    engine,
    supportsJSPI: signals.wasmSuspendingType === "function" && signals.wasmPromisingType === "function",
    stackLeanRecommended: engine !== "v8"
  };
}
function stackProfileEnvironmentDefaults(capabilities) {
  if (capabilities.engine === "v8")
    return { SWIFTTUI_STACK_LEAN_PROFILE: "0" };
  return { SWIFTTUI_LEAN_RETAINED_REUSE: "1" };
}
function readProbe(read, fallback) {
  try {
    return read();
  } catch {
    return fallback;
  }
}

// dist/src/wasi/BrowserWASIBridge.js
var maximumWASIResyncControlBytes = sharedInputQueueDefaultCapacity - 1, BrowserWASIBridge = class {
  stdin = new StdIOPipe;
  stdout = new StdIOPipe;
  stderr = new StdIOPipe;
  environment;
  detachStdout;
  detachStderr;
  decoder = new WebHostOutputDecoder;
  resizeListeners = /* @__PURE__ */ new Set;
  latestResize;
  constructor(options) {
    this.environment = {
      SWIFTTUI_MODE: "browser",
      SWIFTTUI_TRANSPORT: "surface",
      SWIFTTUI_HOST_WIRE_DELTA: "1",
      SWIFTTUI_HOST_WIRE_EDITING_INPUT_V2: "1",
      SWIFTTUI_HOST_WIRE_EDITING_CONVENTION: browserEditingConvention(),
      SWIFTTUI_HOST_WIRE_RELATIVE_ACCESSIBILITY_PATHS: "1",
      SWIFTTUI_GEOMETRY_REVISIONS: "1",
      SWIFTTUI_SCENE: options.sceneId,
      SWIFTTUI_COLUMNS: String(Math.max(1, options.columns)),
      SWIFTTUI_ROWS: String(Math.max(1, options.rows)),
      SWIFTTUI_RENDER_MODE: "async-no-cancel",
      ...stackProfileEnvironmentDefaults(options.engineCapabilities ?? resolveWasmEngineCapabilities()),
      ...options.environment,
      ...options.renderStyle ? { SWIFTTUI_RENDER_STYLE: encodeWebHostTerminalRenderStyleBase64(options.renderStyle) } : {}
    }, this.latestResize = {
      columns: Math.max(1, options.columns),
      rows: Math.max(1, options.rows)
    };
  }
  bindOutput(sink) {
    this.detachStdout?.(), this.detachStderr?.(), this.decoder = new WebHostOutputDecoder, this.detachStdout = this.stdout.consume((chunk) => {
      for (let record of this.decoder.feed(chunk))
        switch (record.type) {
          case "surface":
            sink.presentSurface(record.frame, this.decoder.prepareToPresentSurface(record.frame));
            break;
          case "clipboard":
            sink.writeClipboard?.(record.text);
            break;
          case "runtimeIssue":
            sink.notifyRuntimeIssue?.(record.issue, record.raisedByPage);
            break;
          case "frameDiagnostic":
            sink.recordFrameDiagnostic?.(record.diagnostic);
            break;
          case "surfaceDropped":
            break;
          case "text":
            sink.writeOutput?.(record.text);
            break;
        }
      this.sendPendingResyncRequests();
    }), this.detachStderr = this.stderr.consume((chunk) => {
      sink.writeError?.((/* @__PURE__ */ new TextDecoder()).decode(chunk));
    });
  }
  resize(columns, rows, cellWidth, cellHeight) {
    let normalizedColumns = Math.max(1, columns), normalizedRows = Math.max(1, rows);
    this.environment.SWIFTTUI_COLUMNS = String(normalizedColumns), this.environment.SWIFTTUI_ROWS = String(normalizedRows), this.latestResize = {
      columns: normalizedColumns,
      rows: normalizedRows,
      cellWidth,
      cellHeight
    }, this.stdin.write(encodeResizeControlMessage(columns, rows, cellWidth, cellHeight));
    for (let listener of this.resizeListeners)
      listener(normalizedColumns, normalizedRows, cellWidth, cellHeight);
  }
  updateRenderStyle(style) {
    this.environment.SWIFTTUI_RENDER_STYLE = encodeWebHostTerminalRenderStyleBase64(style), this.stdin.write(encodeRenderStyleControlMessage(style));
  }
  updatePointerCapabilities(supportsScrollPanning) {
    this.stdin.write(encodePointerCapabilitiesControlMessage(supportsScrollPanning));
  }
  sendInput(chunk) {
    this.stdin.write(chunk);
  }
  requestImagePayloads(ids) {
    let acceptedIds = this.decoder.requestImagePayloads(ids);
    return this.sendPendingResyncRequests(), acceptedIds;
  }
  notifyInputCapacityAvailable() {
    this.sendPendingResyncRequests();
  }
  subscribeResize(listener) {
    return this.resizeListeners.add(listener), listener(this.latestResize.columns, this.latestResize.rows, this.latestResize.cellWidth, this.latestResize.cellHeight), () => {
      this.resizeListeners.delete(listener);
    };
  }
  sendPendingResyncRequests() {
    while (!0) {
      let request = this.decoder.takeResyncRequest(maximumWASIResyncControlBytes);
      if (!request)
        return;
      if (!deliverToStdIOPipe(this.stdin, encodeResyncControlMessage(request))) {
        this.decoder.resyncRequestDeliveryFailed(request);
        return;
      }
    }
  }
  dispose() {
    this.detachStdout?.(), this.detachStderr?.(), this.resizeListeners.clear(), this.stdin.close(), this.stdout.close(), this.stderr.close();
  }
};

// dist/src/WebHostApp.js
async function createWebHostApp(options) {
  let manifest = await resolveManifest(options), controller = new InternalWebHostAppController({
    mount: options.mount,
    manifest,
    style: options.style,
    environment: options.environment,
    embeddedHost: options.embeddedHost,
    bridgeFactory: options.bridgeFactory,
    initialSceneId: options.initialSceneId,
    createElement: options.createElement,
    sceneRuntimeFactory: options.sceneRuntimeFactory ?? ((runtimeOptions) => new WebHostSceneRuntime(runtimeOptions)),
    suspendHiddenScenes: options.suspendHiddenScenes,
    visibilityDocument: options.visibilityDocument ?? defaultVisibilityDocument(),
    sceneFrame: options.sceneFrame,
    paintScheduling: options.paintScheduling,
    accessibilitySettings: options.accessibilitySettings,
    sceneNavigation: options.sceneNavigation
  });
  try {
    await controller.initialize();
  } catch (error) {
    throw await controller.dispose(), error;
  }
  return controller;
}
var InternalWebHostAppController = class {
  scenes;
  selectedSceneId;
  mount;
  sceneRoot;
  style;
  environment;
  embeddedHost;
  bridgeFactory;
  sceneRuntimeFactory;
  sessions = /* @__PURE__ */ new Map;
  failures = /* @__PURE__ */ new Map;
  failurePanel;
  selection = 0;
  suspendHiddenScenes;
  sceneFrame;
  paintScheduling;
  visibilityDocument;
  detachVisibilityListener;
  disposed = !1;
  sceneNavigation;
  accessibilitySettings;
  constructor(options) {
    this.mount = options.mount;
    let settingsEnabled = options.accessibilitySettings ?? !0, initialStyle = {
      ...options.style,
      ...settingsEnabled ? readWebHostAccessibilityPreferences() : {}
    };
    if (this.style = normalizeWebHostTerminalStyle(initialStyle), this.environment = options.environment, this.embeddedHost = options.embeddedHost, this.bridgeFactory = options.bridgeFactory, this.sceneRuntimeFactory = options.sceneRuntimeFactory, this.suspendHiddenScenes = options.suspendHiddenScenes, this.sceneFrame = options.sceneFrame ?? "fill", this.paintScheduling = options.paintScheduling, this.visibilityDocument = options.visibilityDocument, this.scenes = options.manifest.scenes, this.selectedSceneId = options.initialSceneId && options.manifest.scenes.some((scene) => scene.id === options.initialSceneId) ? options.initialSceneId : options.manifest.scenes.find((scene) => scene.id === options.manifest.defaultSceneId)?.id ?? options.manifest.defaultSceneId, this.sceneRoot = (options.createElement ?? defaultCreateElement)("div"), this.sceneRoot.className = "webhost-scene-root", this.sceneRoot.style.boxSizing = "border-box", this.sceneRoot.style.width = "100%", this.sceneRoot.style.height = "100%", this.sceneRoot.style.minWidth = "0", this.sceneRoot.style.minHeight = "0", this.sceneRoot.style.overflow = "hidden", this.sceneFrame === "resizable")
      this.sceneRoot.style.display = "flex", this.sceneRoot.style.justifyContent = "center", this.sceneRoot.style.alignItems = "flex-start";
    else
      this.sceneRoot.style.display = "block";
    let document2 = this.mount.ownerDocument, showNavigation = this.scenes.length > 1 && (options.sceneNavigation ?? !0);
    if (document2 && (settingsEnabled || showNavigation)) {
      let appRoot = document2.createElement("div");
      if (appRoot.className = "webhost-app", Object.assign(appRoot.style, {
        display: "flex",
        flexDirection: "column",
        width: "100%",
        height: "100%",
        minHeight: "0"
      }), showNavigation) {
        let label = document2.createElement("label");
        label.textContent = "Scene ";
        let select = document2.createElement("select");
        select.setAttribute("aria-label", "Scene");
        for (let scene of this.scenes) {
          let option = document2.createElement("option");
          option.value = scene.id, option.textContent = scene.title ?? scene.id, select.append(option);
        }
        select.value = this.selectedSceneId;
        let status = document2.createElement("span");
        status.setAttribute("role", "status"), select.addEventListener("change", async () => {
          select.disabled = !0, status.textContent = "";
          try {
            await this.switchScene(select.value);
          } catch {
            select.value = this.selectedSceneId, status.textContent = "Unable to open this scene. Try selecting it again.";
          } finally {
            if (select.disabled = !1, !this.disposed)
              select.focus({ preventScroll: !0 });
          }
        }), this.sceneNavigation = select, label.append(select, status), appRoot.append(label);
      }
      if (settingsEnabled)
        this.accessibilitySettings = createWebHostAccessibilitySettings(document2, this.style, (preferences) => this.setStyle(preferences)), appRoot.append(this.accessibilitySettings.element);
      this.sceneRoot.style.flex = "1 1 auto", appRoot.append(this.sceneRoot), this.mount.replaceChildren(appRoot);
    } else
      this.mount.replaceChildren(this.sceneRoot);
    this.applyHostFrameStyle();
  }
  async initialize() {
    this.installVisibilityListener(), await this.switchScene(this.selectedSceneId);
  }
  async switchScene(id) {
    if (this.disposed)
      throw Error("SwiftTUI host is disposed");
    let descriptor = this.scenes.find((scene) => scene.id === id);
    if (!descriptor)
      throw Error(`Unknown scene: ${id}`);
    let selection = ++this.selection;
    if (!this.failures.has(id))
      await this.ensureRuntime(descriptor);
    if (this.disposed || selection !== this.selection)
      return;
    if (this.selectedSceneId = id, this.sceneNavigation)
      this.sceneNavigation.value = id;
    for (let [sceneId, { runtime }] of this.sessions)
      runtime?.setVisible(sceneId === id);
    this.showFailure();
  }
  async retryScene() {
    if (this.disposed)
      throw Error("SwiftTUI host is disposed");
    let id = this.selectedSceneId, failure = this.failures.get(id);
    if (!failure)
      return;
    this.failures.delete(id), this.showFailure();
    try {
      await this.switchScene(id);
    } catch (error) {
      if (!this.disposed && !this.failures.has(id)) {
        if (this.failures.set(id, failure), this.selectedSceneId === id)
          this.showFailure();
      }
      throw error;
    }
  }
  setStyle(style) {
    if (this.disposed)
      return;
    let merged = mergeWebHostTerminalStyle(this.style, style);
    this.style = merged, this.accessibilitySettings?.update(this.style);
    for (let { runtime } of this.sessions.values())
      runtime?.setStyle(this.style);
    this.applyHostFrameStyle();
  }
  async dispose() {
    if (this.disposed)
      return;
    this.disposed = !0, this.detachVisibilityListener?.(), this.detachVisibilityListener = void 0;
    let errors = [];
    for (let id of this.sessions.keys())
      try {
        this.releaseSession(id);
      } catch (error) {
        errors.push(error);
      }
    if (this.failures.clear(), this.failurePanel = void 0, this.mount.replaceChildren(), errors.length)
      throw AggregateError(errors, "Scene disposal failed");
  }
  installVisibilityListener() {
    let visibilityDocument = this.visibilityDocument;
    if (!visibilityDocument)
      return;
    let listener = () => {
      let visible = !visibilityDocument.hidden;
      for (let { runtime } of this.sessions.values())
        runtime?.setDocumentVisible(visible);
    };
    visibilityDocument.addEventListener("visibilitychange", listener), this.detachVisibilityListener = () => {
      visibilityDocument.removeEventListener("visibilitychange", listener);
    };
  }
  ensureRuntime(descriptor) {
    let id = descriptor.id, existing = this.sessions.get(id);
    if (existing)
      return existing.ready;
    let session = { ready: Promise.resolve().then(() => this.mountSession(descriptor, session)) };
    return this.sessions.set(id, session), session.ready;
  }
  async mountSession(descriptor, session) {
    let id = descriptor.id, current = () => this.sessions.get(id) === session;
    if (!current())
      return;
    try {
      let bridge = this.makeBridge(id, descriptor);
      if (!current()) {
        bridge.dispose();
        return;
      }
      session.bridge = bridge;
      let runtime = this.sceneRuntimeFactory({
        mount: this.sceneRoot,
        descriptor,
        style: this.style,
        bridge,
        onInput: (chunk) => bridge.sendInput(chunk),
        onSceneFailure: (summary, previousOutput) => {
          if (this.disposed || !current())
            return;
          this.failures.set(id, {
            summary: summary.slice(0, 1024),
            previousOutput: previousOutput?.slice(-maximumDiagnosticText)
          });
          try {
            this.releaseSession(id);
          } finally {
            if (!this.disposed && this.selectedSceneId === id)
              this.showFailure();
          }
        },
        suspendWhenHidden: this.suspendHiddenScenes,
        sceneFrame: this.sceneFrame,
        paintScheduling: this.paintScheduling
      });
      if (!current()) {
        runtime.dispose();
        return;
      }
      if (session.runtime = runtime, await runtime.mount(), !current())
        return;
      if (runtime.setVisible(id === this.selectedSceneId), current() && this.visibilityDocument)
        runtime.setDocumentVisible(!this.visibilityDocument.hidden);
    } catch (error) {
      if (current())
        this.releaseSession(id);
      throw error;
    }
  }
  releaseSession(id) {
    let session = this.sessions.get(id);
    if (!session)
      return;
    this.sessions.delete(id);
    try {
      session.runtime?.dispose();
    } finally {
      session.bridge?.dispose();
    }
  }
  showFailure() {
    this.failurePanel?.remove(), this.failurePanel = void 0;
    let id = this.selectedSceneId, failure = this.failures.get(id), document2 = this.mount.ownerDocument;
    if (!failure || !document2)
      return;
    let panel = document2.createElement("section");
    panel.className = "webhost-scene webhost-scene--failed", panel.dataset.sceneId = id, Object.assign(panel.style, {
      overflow: "auto",
      color: "#fff",
      background: "#402020",
      padding: "8px"
    });
    let diagnostic = document2.createElement("p");
    diagnostic.className = "webhost-scene__diagnostic", diagnostic.setAttribute("role", "status"), diagnostic.textContent = failure.summary;
    let retry = document2.createElement("button");
    if (retry.type = "button", retry.textContent = "Retry scene", retry.addEventListener("click", async () => {
      if (this.failurePanel !== panel)
        return;
      retry.disabled = !0;
      try {
        await this.retryScene();
      } catch {}
    }), panel.append(diagnostic, retry), failure.previousOutput?.trim()) {
      let details = document2.createElement("details"), label = document2.createElement("summary");
      label.textContent = "Application output";
      let output = document2.createElement("pre");
      output.textContent = failure.previousOutput, output.style.whiteSpace = "pre-wrap", output.style.overflowWrap = "anywhere", details.append(label, output), panel.append(details);
    }
    this.sceneRoot.appendChild(panel), this.failurePanel = panel;
  }
  makeBridge(sceneId, descriptor) {
    if (this.bridgeFactory)
      return this.bridgeFactory({
        sceneId,
        descriptor,
        style: this.style,
        environment: this.environment
      });
    if (this.embeddedHost)
      return new WebSocketSceneBridge({
        sceneId,
        token: this.embeddedHost.token,
        baseURL: this.embeddedHost.webSocketBaseURL,
        webSocketFactory: this.embeddedHost.webSocketFactory
      });
    return new BrowserWASIBridge({
      sceneId,
      columns: 80,
      rows: 24,
      environment: this.environment,
      renderStyle: this.style
    });
  }
  applyHostFrameStyle() {
    this.mount.style.background = "linear-gradient(180deg, #0f172a 0%, #111827 100%)", this.mount.style.boxSizing = "border-box", this.mount.style.minWidth = "0", this.mount.style.minHeight = "0", this.mount.style.overflow = "hidden", this.mount.style.display = "block", this.mount.style.padding = "1rem";
  }
};
function defaultVisibilityDocument() {
  if (typeof document > "u")
    return;
  return document;
}
function defaultCreateElement(tagName) {
  if (typeof document > "u")
    throw Error("document is not available");
  return document.createElement(tagName);
}
async function resolveManifest(options) {
  if (options.manifest)
    return loadWebHostSceneManifest(options.manifest);
  if (options.manifestUrl)
    return loadWebHostSceneManifest(options.manifestUrl);
  return normalizeWebHostSceneManifest([{
    id: "main",
    title: "Main",
    isDefault: !0
  }]);
}

// dist/src/browser.js
async function bootstrap() {
  let mount = document.getElementById("webhost-root");
  if (!mount)
    throw Error("webhost root element not found");
  let config = window.__WEBTUI__ ?? {}, pageURL = new URL(globalThis.location?.href ?? import.meta.url), embeddedToken = config.embeddedHost?.token ?? pageURL.searchParams.get("token") ?? void 0, controller = await createWebHostApp({
    mount,
    manifestUrl: tokenizedURL(config.manifestUrl ?? new URL("./scene-manifest.json", pageURL), embeddedToken),
    initialSceneId: config.initialSceneId,
    style: config.style,
    sceneFrame: config.sceneFrame ?? "resizable",
    embeddedHost: embeddedToken ? {
      token: embeddedToken,
      webSocketBaseURL: config.embeddedHost?.webSocketBaseURL ?? new URL("./", pageURL).href
    } : void 0
  });
  window.__WEBTUI_APP__ = controller;
}
bootstrap().catch((error) => {
  let mount = document.getElementById("webhost-root");
  if (!mount)
    throw error;
  mount.setAttribute("role", "alert"), mount.textContent = error instanceof Error ? error.message : String(error);
});
function tokenizedURL(value, token) {
  if (!token)
    return value;
  let url = new URL(String(value), globalThis.location?.href ?? import.meta.url);
  return url.searchParams.set("token", token), url;
}
