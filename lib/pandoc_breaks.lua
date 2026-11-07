-- Pandoc Lua filter that tidies the line breaks (<br>) of forum posts, run on
-- every html -> gfm conversion: by `pandoc --lua-filter` and by
-- lib/pandoc_worker.lua. Forum software sprinkled <br> where a paragraph break
-- was meant, and since pandoc 3.x writes a hard break as a trailing "\" (it
-- used to be two invisible spaces), every stray one now shows in the markdown.
--
--   - Whitespace next to a line break is dropped: it means nothing there.
--   - A line break at the start or end of bold / italic / underline (and the
--     like) moves outside of it. GFM has no way to write it inside: pandoc
--     would write <b>x<br></b> as "**x\**". Where two or more line breaks
--     in a row sit in the middle of one, it is split in two around them.
--   - Two or more line breaks in a row become a paragraph break.
--   - Line breaks at the start or end of a paragraph are dropped.
--   - Table cells cannot hold several paragraphs in GFM, so in them a run of
--     line breaks becomes a single one instead.

local EMPHASIS = {
  Strong = true, Emph = true, Underline = true, Strikeout = true,
  Superscript = true, Subscript = true, SmallCaps = true, Span = true,
}

local function is_space(el) return el.t == "Space" or el.t == "SoftBreak" end
local function is_break(el) return el.t == "LineBreak" end

local function drop_space_around_breaks(inlines)
  local out = pandoc.Inlines{}
  for _, el in ipairs(inlines) do
    if is_break(el) then
      while #out > 0 and is_space(out[#out]) do out:remove(#out) end
      out:insert(el)
    elseif not (is_space(el) and #out > 0 and is_break(out[#out])) then
      out:insert(el)
    end
  end
  return out
end

-- Called bottom-up, so the content of an element has been tidied before the
-- list holding the element: breaks in nested emphasis move out one level at a
-- time, and spaces next to them are already gone.
-- The breaks of an emphasis element that move out of it: those at its start
-- or end, and runs of two or more (a paragraph break) in its middle, where the
-- element is split in two around them. Single breaks in the middle stay.
local function hoist_from(el, out)
  local content, first, chunk, i = el.content, true, pandoc.Inlines{}, 1
  local function emit_chunk()
    if #chunk == 0 then return end
    local copy = el:clone()
    copy.content = chunk
    if not first and copy.identifier then copy.identifier = "" end
    out:insert(copy)
    first, chunk = false, pandoc.Inlines{}
  end
  while i <= #content do
    local j = i
    while j <= #content and is_break(content[j]) do j = j + 1 end
    if j == i then
      chunk:insert(content[i])
      i = i + 1
    else
      local at_edge = #chunk == 0 or j > #content
      if at_edge or j - i >= 2 then
        emit_chunk()
        for _ = i, j - 1 do out:insert(pandoc.LineBreak()) end
      else
        chunk:insert(content[i])
      end
      i = j
    end
  end
  emit_chunk()
  if first and el.t == "Span" and el.identifier ~= "" then
    el.content = pandoc.Inlines{}
    out:insert(el)
  end
end

local function hoist_breaks(inlines)
  local out = pandoc.Inlines{}
  for _, el in ipairs(drop_space_around_breaks(inlines)) do
    if EMPHASIS[el.t] then
      hoist_from(el, out)
    else
      out:insert(el)
    end
  end
  return drop_space_around_breaks(out)
end

local function trim(inlines)
  while #inlines > 0 and (is_break(inlines[1]) or is_space(inlines[1])) do inlines:remove(1) end
  while #inlines > 0 and (is_break(inlines[#inlines]) or is_space(inlines[#inlines])) do inlines:remove(#inlines) end
  return inlines
end

-- Splits at each run of two or more line breaks; returns the non-empty parts.
local function split_paragraphs(inlines)
  local parts, cur, i = {}, pandoc.Inlines{}, 1
  while i <= #inlines do
    local j = i
    while j <= #inlines and is_break(inlines[j]) do j = j + 1 end
    if j - i >= 2 then
      parts[#parts + 1] = cur
      cur = pandoc.Inlines{}
      i = j
    else
      cur:insert(inlines[i])
      i = i + 1
    end
  end
  parts[#parts + 1] = cur
  local out = {}
  for _, p in ipairs(parts) do
    p = trim(p)
    if #p > 0 then out[#out + 1] = p end
  end
  return out
end

local function single_breaks(inlines)
  local out = pandoc.Inlines{}
  for _, el in ipairs(inlines) do
    if not (is_break(el) and #out > 0 and is_break(out[#out])) then out:insert(el) end
  end
  return trim(out)
end

local function drop_if_empty(el)
  if #el.content == 0 then return {} end
  return el
end

local in_cells = {
  Para = function(el) el.content = single_breaks(el.content); return drop_if_empty(el) end,
  Plain = function(el) el.content = single_breaks(el.content); return drop_if_empty(el) end,
}

local paragraphs = {
  traverse = "topdown",
  Blocks = function(blocks)
    local out = pandoc.Blocks{}
    for _, b in ipairs(blocks) do
      if b.t == "Para" or b.t == "Plain" then
        local parts = split_paragraphs(b.content)
        -- Several Plain blocks in a row would run together; as paragraphs
        -- they get the blank line between them that the <br><br> meant.
        local make = (#parts > 1 or b.t == "Para") and pandoc.Para or pandoc.Plain
        for _, p in ipairs(parts) do out:insert(make(p)) end
      else
        out:insert(b)
      end
    end
    return out
  end,
  Header = function(el) el.content = single_breaks(el.content); return el end,
  Table = function(el) return el:walk(in_cells), false end,
}

return {
  { Inlines = hoist_breaks },
  paragraphs,
}
