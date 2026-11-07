-- Long-lived pandoc worker, run as `pandoc lua lib/pandoc_worker.lua`.
-- Starting pandoc takes ~210 ms on this system, far more than a typical
-- conversion, so one process serves many documents.
--
-- Protocol, one request per line on stdin: from<TAB>to<TAB>infile<TAB>outfile
-- Reply on stdout: "OK" after writing outfile, or "ERR". The client answers an
-- ERR by running the real pandoc CLI, so anything this worker cannot reproduce
-- exactly (invalid UTF-8, logged warnings, errors) behaves as it always did.

-- The CLI drops CRs and expands tabs before reading; pandoc.read does not.
local function cli_input_filter(text)
  text = text:gsub("\r", "")
  if not text:find("\t", 1, true) then return text end
  local out = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local col, parts, pos = 0, {}, 1
    while true do
      local tab = line:find("\t", pos, true)
      if not tab then parts[#parts + 1] = line:sub(pos); break end
      local seg = line:sub(pos, tab - 1)
      col = utf8.len(seg)
      parts[#parts + 1] = seg .. string.rep(" ", 4 - col % 4)
      pos = tab + 1
    end
    out[#out + 1] = table.concat(parts)
  end
  return table.concat(out, "\n") .. "\n"
end

-- The same filters `pandoc --lua-filter=lib/pandoc_breaks.lua` runs on html.
local script_dir = ((arg and arg[0]) or PANDOC_SCRIPT_FILE or ""):match("^(.*)/[^/]*$") or "."
local html_filters = dofile(script_dir .. "/pandoc_breaks.lua")

local function convert(from, to, infile, outfile)
  local fh = assert(io.open(infile, "rb"))
  local text = fh:read("a")
  fh:close()
  if not utf8.len(text) then return false end

  local msgs, out = pandoc.log.silence(function()
    local doc = pandoc.read(cli_input_filter(text), from)
    if from:match("^html") then
      for _, filter in ipairs(html_filters) do doc = doc:walk(filter) end
    end
    return pandoc.write(doc, to, { wrap_text = "none" })
  end)
  -- INFO messages (skipped tags and the like) are hidden by the CLI as well.
  for _, msg in ipairs(msgs) do
    if not pandoc.json.encode(msg):find('"verbosity":"INFO"', 1, true) then return false end
  end
  -- The CLI ends non-standalone output with exactly this newline rule.
  if out == "" or out:sub(-1) ~= "\n" then out = out .. "\n" end

  fh = assert(io.open(outfile, "wb"))
  fh:write(out)
  fh:close()
  return true
end

for line in io.lines() do
  local from, to, infile, outfile = line:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$")
  local ok, done = pcall(convert, from, to, infile, outfile)
  io.stdout:write((ok and done) and "OK\n" or "ERR\n")
  io.stdout:flush()
end
