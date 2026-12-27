--[[
mime.lua: a pandoc reader for emails (.eml) and saved web pages (.mhtml, .mht)

  pandoc -f mime.lua mail.eml -o mail.docx
  pandoc -f mime.lua page.mhtml -t markdown --extract-media=. -o page.md

Nothing is loaded from the internet or from your disk because a message asks for it:
only pictures inside the file are used.
MIT license. https://github.com/agentoprimus/pandoc-mime-reader
]]

local MAX_DEPTH = 20
-- Before 3.8.3, pandoc loses the pictures and warnings of a reader. Then the pictures go into the text as data: addresses.
local CAN_STORE = PANDOC_VERSION >= '3.8.3'

local said = {}
local function warn(text)
  if said[text] then return end
  said[text] = true
  local msg = 'mime.lua: ' .. text
  if CAN_STORE then pandoc.log.warn(msg) else io.stderr:write('[WARNING] ' .. msg .. '\n') end
end

--- Without spaces at both ends. (The pattern '%s+$' is very slow on long runs of spaces.)
local function trim(text)
  local first, last = text:find('%S') or #text + 1, #text
  while last >= first and text:find('^%s', last) do last = last - 1 end
  return text:sub(first, last)
end

---------------------------------------------------------------- Decoding

local B64 = {}
for i, c in ipairs({ ('ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'):byte(1, 64) }) do B64[c] = i - 1 end

local function base64(text)
  if CAN_STORE and #text > 50000 then -- pandoc's own decoder is ten times faster. A data: address loads nothing.
    local ok, _, bytes = pcall(pandoc.mediabag.fetch, 'data:application/octet-stream;base64,' .. text:gsub('[^%w+/=]', ''))
    if ok and bytes and #bytes > 0 then return bytes end
  end
  text = text:gsub('=[^=]*$', ''):gsub('[^%w+/]', '')
  local done, out, n, char, byte = {}, {}, 0, string.char, string.byte
  local whole = #text - #text % 4
  for i = 1, whole, 4 do
    local a, b, c, d = byte(text, i, i + 3)
    local v = B64[a] << 18 | B64[b] << 12 | B64[c] << 6 | B64[d]
    n = n + 1
    out[n] = char(v >> 16, v >> 8 & 255, v & 255)
    if n == 8192 then -- saves memory
      done[#done + 1] = table.concat(out, '', 1, n)
      n = 0
    end
  end
  local a, b, c = byte(text, whole + 1, #text)
  if b then
    local v = B64[a] << 18 | B64[b] << 12 | (c and B64[c] or 0) << 6
    n = n + 1
    out[n] = c and char(v >> 16, v >> 8 & 255) or char(v >> 16)
  end
  done[#done + 1] = table.concat(out, '', 1, n)
  return table.concat(done)
end

local function to_base64(bytes)
  local chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
  local function pick(i) return chars:sub(i + 1, i + 1) end
  return (bytes:gsub('..?.?', function(s)
    local a, b, c = s:byte(1, 3)
    local v = a << 16 | (b or 0) << 8 | (c or 0)
    return pick(v >> 18) .. pick(v >> 12 & 63) .. (b and pick(v >> 6 & 63) or '=') .. (c and pick(v & 63) or '=')
  end))
end

local function unhex(h) return string.char(tonumber(h, 16)) end

local function quoted_printable(text)
  if text:find('[ \t]\r?\n') then -- spaces at the end of a line do not count
    text = text:gsub('[^\n]+', function(line)
      local last = #line
      while last > 0 and line:find('^[ \t\r]', last) do last = last - 1 end
      return line:sub(1, last)
    end)
  end
  return (text:gsub('=\r?\n', ''):gsub('=(%x%x)', unhex))
end

local CP1252 = { 0x20AC, 0x81, 0x201A, 0x192, 0x201E, 0x2026, 0x2020, 0x2021, 0x2C6, 0x2030, 0x160, 0x2039, 0x152, 0x8D, 0x17D, 0x8F,
  0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x2DC, 0x2122, 0x161, 0x203A, 0x153, 0x9D, 0x17E, 0x178 }

local function from_cp1252(text)
  return (text:gsub('[\128-\255]', function(c)
    local b = c:byte()
    return utf8.char(b < 160 and CP1252[b - 127] or b)
  end))
end

--- UTF-8 with some broken bytes: replaces only those. Returns nil if most of it is not UTF-8 at all.
local function repair_utf8(text)
  local out, pos, broken = {}, 1, 0
  while true do
    local ok, bad = utf8.len(text, pos)
    if ok then break end
    broken = broken + 1
    out[#out + 1] = text:sub(pos, bad - 1)
    out[#out + 1] = '\u{FFFD}'
    pos = bad + 1
    while pos <= #text and text:byte(pos) >= 128 and text:byte(pos) < 192 do pos = pos + 1 end
  end
  out[#out + 1] = text:sub(pos)
  local result = table.concat(out)
  local _, good = result:gsub('[\194-\244][\128-\191]+', '')
  if good - broken > broken then return result end
end

local WESTERN = { ['iso-8859-1'] = true, ['latin1'] = true, ['windows-1252'] = true, ['cp1252'] = true }
--- Text in any character set -> UTF-8
local function to_utf8(text, charset)
  charset = trim((charset or ''):lower())
  if WESTERN[charset] then return from_cp1252(text) end
  if charset ~= '' and charset ~= 'utf-8' and charset ~= 'utf8' and charset ~= 'us-ascii' and charset ~= 'ascii' then
    local names = { charset, (charset:gsub('^windows%-', 'CP')), charset:upper() }
    if charset == 'gb2312' then table.insert(names, 1, 'GBK') end
    if utf8.len(text) and text:find('[\194-\244][\128-\191]') and not charset:find('^utf') then return text end -- wrong label
    for _, name in ipairs(names) do
      local ok, result = pcall(function() return pandoc.text.fromencoding(text, name) end)
      if ok and result then return result end
    end
    warn('this pandoc does not know the character set "' .. charset .. '", some letters are probably wrong')
  end
  if utf8.len(text) then return text end
  return repair_utf8(text) or from_cp1252(text)
end

---------------------------------------------------------------- Headers

--- "=?utf-8?B?...?=" -> text
local function decode_words(text)
  text = text:gsub('(=%?[^?%s]+%?[bBqQ]%?[^?]*%?=)%s+(=%?)', '%1%2'):gsub('(=%?[^?%s]+%?[bBqQ]%?[^?]*%?=)%s+(=%?)', '%1%2')
  -- A letter may be cut in two between words of the same kind, so join the bytes first
  local out, pos, set, bytes = {}, 1, nil, ''
  local function flush()
    if set then out[#out + 1] = to_utf8(bytes, set) end
    set, bytes = nil, ''
  end
  while true do
    local s, e, charset, kind, data = text:find('=%?([^?%s]+)%?([bBqQ])%?([^?]*)%?=', pos)
    if not s then break end
    if s > pos then flush(); out[#out + 1] = to_utf8(text:sub(pos, s - 1)) end
    charset = charset:gsub('%*.*$', ''):lower()
    if set ~= charset then flush() end
    set = charset
    bytes = bytes .. (kind:lower() == 'b' and base64(data) or (data:gsub('_', ' '):gsub('=(%x%x)', unhex)))
    pos = e + 1
  end
  flush()
  out[#out + 1] = to_utf8(text:sub(pos))
  return (table.concat(out):gsub('%c+', ' '))
end

--- Splits a part into its headers (lower-case names) and the position where its body starts
local function read_headers(data, first, last)
  local headers, order, pos, name = {}, 0, first, nil
  local function done()
    for key, pieces in pairs(headers) do headers[key] = table.concat(pieces, ' ') end
    return headers
  end
  while pos <= last do
    local eol = data:find('\n', pos, true) or last + 1
    if eol > last + 1 then eol = last + 1 end
    local line = data:sub(pos, eol - 1):gsub('\r$', '')
    if line == '' then return done(), eol + 1, order end
    if line:find('^[ \t]') and name then
      table.insert(headers[name], (line:gsub('^[ \t]+', '')))
    else
      local key, value = line:match('^([^%s:]+)[ \t]*:[ \t]*(.*)$')
      if key then
        name = key:lower()
        order = order + 1
        if headers[name] then name = name .. ' (again)' end
        headers[name] = { value }
      elseif not (order == 0 and line:find('^>?From ')) then
        return done(), pos, order -- no empty line before the text
      end
    end
    pos = eol + 1
  end
  return done(), last + 1, order
end

--- 'text/html; charset="utf-8"' -> 'text/html', { charset = 'utf-8' }
local function parse_params(value)
  value = (value or ''):sub(1, 10000)
  local main, params, pieces = (value:match('^%s*([^;%s]*)') or ''):lower(), {}, {}
  local pos = value:find(';', 1, true)
  while pos do
    local s, e, key = value:find('^[;%s]*([^=;%s]+)%s*=%s*', pos)
    if not s then
      pos = value:find(';', pos + 1, true)
    else
      local text
      if value:sub(e + 1, e + 1) == '"' then
        local i, buffer = e + 2, {}
        while i <= #value do
          local c = value:sub(i, i)
          if c == '\\' then i = i + 1; c = value:sub(i, i) elseif c == '"' then break end
          buffer[#buffer + 1] = c
          i = i + 1
        end
        text, pos = table.concat(buffer), i + 1
      else
        text = value:match('^[^;%s]*', e + 1)
        pos = e + 1 + #text
      end
      key = key:lower()
      local base, index, star = key:match('^([^*]+)%*(%d*)(%*?)$')
      if base then -- RFC 2231: name*=utf-8''caf%C3%A9 or name*0="long", name*1="er"
        pieces[base] = pieces[base] or {}
        pieces[base][tonumber(index) or 0] = { text, index == '' or star == '*' }
      else
        params[key] = params[key] or text
      end
      pos = value:find(';', pos, true)
    end
  end
  for base, list in pairs(pieces) do
    local buffer, charset, i = {}, nil, 0
    while list[i] do
      local text, encoded = list[i][1], list[i][2]
      if encoded then
        if i == 0 then
          local set, rest = text:match("^([^']*)'[^']*'(.*)$")
          if set then charset, text = set, rest end
        end
        text = text:gsub('%%(%x%x)', unhex)
      end
      buffer[#buffer + 1] = text
      i = i + 1
    end
    params[base] = to_utf8(table.concat(buffer), charset)
  end
  return main, params
end

local MONTHS = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }

--- 'Sat, 26 Dec 2026 10:00:00 +0200' -> '2026-12-26'
local function iso_date(text)
  local day, month, year = text:match('(%d%d?)%s+(%a%a%a)%a*%s+(%d%d%d?%d?)')
  local m = month and MONTHS[month:lower()]
  if not m then return text end
  year = tonumber(year)
  if year < 100 then year = year + (year < 70 and 2000 or 1900) end
  return string.format('%04d-%02d-%02d', year, m, tonumber(day))
end

---------------------------------------------------------------- Structure

--- The body of a multipart as a list of { first, last } positions
local function split_parts(data, first, last, boundary)
  local marker, parts, start, pos = '--' .. boundary, {}, nil, first
  while true do
    local s, e = data:find(marker, pos, true)
    if not s or e > last then break end
    pos = e + 1
    if s == first or data:sub(s - 1, s - 1) == '\n' then
      local after = data:match('^%-?%-?[ \t]*\r?\n?', pos)
      local tail = data:sub(pos, pos + 1)
      -- "--abc" must not match the line "--abcdef" of an inner part
      if tail == '--' or tail == '' or tail:find('^[ \t\r\n]') then
        if start then
          local stop = s - 2
          if data:sub(stop, stop) == '\r' then stop = stop - 1 end
          parts[#parts + 1] = { start, stop }
        end
        if tail == '--' then return parts, true end
        start = pos + #after
      end
    end
  end
  if start and start <= last then parts[#parts + 1] = { start, last } end
  return parts, false
end

local function parse_part(data, first, last, depth, default_type)
  local headers, body, count = read_headers(data, first, last)
  local kind, params = parse_params(headers['content-type'])
  if not kind:find('^[%w.+-]+/[%w.+-]+$') then kind = default_type or 'text/plain' end
  local disposition, dparams = parse_params(headers['content-disposition'])
  local name = dparams.filename or params.name
  local part = {
    headers = headers, count = count, type = kind, params = params, first = body, last = last,
    attachment = disposition == 'attachment', name = name and decode_words(name),
    id = headers['content-id'] and headers['content-id']:match('^%s*<?(.-)>?%s*$'),
    location = headers['content-location'] and (headers['content-location']:gsub('%s+', '')),
  }
  if kind:find('^multipart/') and depth < MAX_DEPTH then
    if params.boundary and params.boundary ~= '' then
      local ranges, closed = split_parts(data, body, last, params.boundary)
      if #ranges == 0 then
        warn('no parts found in ' .. kind .. ', reading it as text')
        part.type = 'text/plain'
      else
        if not closed then warn('the file seems to be cut off') end
        part.parts = {}
        for i, range in ipairs(ranges) do
          part.parts[i] = parse_part(data, range[1], range[2], depth + 1, kind == 'multipart/digest' and 'message/rfc822' or nil)
        end
      end
    else
      part.type = 'text/plain'
    end
  elseif kind == 'message/rfc822' and depth < MAX_DEPTH then
    local encoding = (headers['content-transfer-encoding'] or ''):lower()
    if encoding:find('base64') or encoding:find('quoted') then
      part.data = encoding:find('base64') and base64(data:sub(body, last)) or quoted_printable(data:sub(body, last))
      part.message = parse_part(part.data, 1, #part.data, depth + 1)
    else
      part.message = parse_part(data, body, last, depth + 1)
    end
  end
  return part
end

local function content(data, part)
  local encoding = (part.headers['content-transfer-encoding'] or ''):lower():match('[%w-]+')
  local raw = data:sub(part.first, part.last)
  if encoding == 'base64' then return base64(raw) end
  if encoding == 'quoted-printable' then return quoted_printable(raw) end
  return raw
end

---------------------------------------------------------------- Pictures

local EXTENSION = { ['image/jpeg'] = 'jpg', ['image/jpg'] = 'jpg', ['image/pjpeg'] = 'jpg', ['image/png'] = 'png', ['image/x-png'] = 'png', ['image/gif'] = 'gif',
  ['image/webp'] = 'webp', ['image/svg+xml'] = 'svg', ['image/bmp'] = 'bmp', ['image/tiff'] = 'tiff', ['image/avif'] = 'avif',
  ['image/x-icon'] = 'ico', ['image/vnd.microsoft.icon'] = 'ico', ['image/heic'] = 'heic', ['image/x-emf'] = 'emf', ['image/x-wmf'] = 'wmf' }
local TYPE = { jpeg = 'image/jpeg', jpg = 'image/jpeg' }
for kind, ext in pairs(EXTENSION) do if not kind:find('x%-') and ext ~= 'jpg' then TYPE[ext] = kind end end

local function image_type(part)
  if EXTENSION[part.type] then return part.type end
  if part.type == 'application/octet-stream' and part.name then return TYPE[(part.name:match('%.(%w+)$') or ''):lower()] end
end

--- Stores a picture in the document under a harmless, unique name
local counter = {}
local function store_bytes(bytes, kind, name)
  name = name:gsub('%%(%x%x)', unhex):gsub('^.*[/\\]', ''):gsub('%.%w+$', ''):gsub('[^%w_-]+', '-'):gsub('^%-+', ''):sub(1, 60):gsub('%-$', '')
  if name == '' then name = 'image' end
  local ext, path = EXTENSION[kind], nil
  repeat
    local key = name:lower() .. '.' .. ext
    local n = (counter[key] or 0) + 1
    counter[key] = n
    path = name .. (n > 1 and '-' .. n or '') .. '.' .. ext
  until not pandoc.mediabag.lookup(path)
  pandoc.mediabag.insert(path, kind, bytes)
  return path
end

local function store(data, part, kind)
  if part.stored then return part.stored end
  if CAN_STORE then
    local bytes = content(data, part)
    if #bytes > 0 then
      part.stored = store_bytes(bytes, kind, part.name or (part.location and part.location:gsub('[?#].*$', ''):match('([^/:]+)$')) or 'image')
    end
  else
    if part.last - part.first > 1000000 and PANDOC_VERSION < '3.8.2' then warn('large pictures need a lot of memory in this version of pandoc, 3.8.3 or newer is better') end
    local bytes = content(data, part)
    part.stored = #bytes > 0 and 'data:' .. kind .. ';base64,' .. to_base64(bytes) or nil
  end
  return part.stored
end

--- A picture that is written into the HTML itself. Rebuilt from its bytes, nothing of the address is kept.
local function store_data_uri(uri)
  local kind, text = uri:match('^[dD][aA][tT][aA]:([%w/.+-]+);[bB][aA][sS][eE]64,(.*)$')
  kind = kind and kind:lower()
  if not kind or not EXTENSION[kind] then return nil end
  local bytes = base64(text:gsub('%%(%x%x)', unhex))
  if #bytes == 0 then return nil end
  return CAN_STORE and store_bytes(bytes, kind, 'image') or 'data:' .. kind .. ';base64,' .. to_base64(bytes)
end

--- Joins an address in a page with the address of the page
local function resolve(base, ref)
  if ref:find('^%a[%w+.-]*:') or not base then return ref end
  local scheme, host, path = base:match('^(%a[%w+.-]*:)//([^/?#]*)([^?#]*)')
  if not scheme then return ref end
  if ref:sub(1, 2) == '//' then return scheme .. ref end
  if ref:sub(1, 1) ~= '/' then ref = (path:match('^.*/') or '/') .. ref end
  local query = ref:match('[?#].*$') or ''
  local out = {}
  for piece in ref:gsub('[?#].*$', ''):gmatch('[^/]+') do
    if piece == '..' then out[#out] = nil elseif piece ~= '.' then out[#out + 1] = piece end
  end
  return scheme .. '//' .. host .. '/' .. table.concat(out, '/') .. query
end

local function unescape_url(text) return (text:gsub('%%(%x%x)', unhex)) end

---------------------------------------------------------------- Text

local function lines_of(text)
  local lines = {}
  for line in (text:gsub('\r\n?', '\n') .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = line end
  return lines
end

local function plain_blocks(lines, depth)
  local blocks, i = pandoc.List(), 1
  while i <= #lines do
    if lines[i]:find('^>') and depth < MAX_DEPTH then
      local quoted = {}
      while lines[i] and lines[i]:find('^>') do
        quoted[#quoted + 1] = lines[i]:gsub('^> ?', '')
        i = i + 1
      end
      local inner = plain_blocks(quoted, depth + 1)
      if #inner > 0 then blocks:insert(pandoc.BlockQuote(inner)) end
    elseif lines[i]:find('^%s*$') then
      i = i + 1
    else
      local inlines = pandoc.List()
      while lines[i] and not lines[i]:find('^%s*$') and not (lines[i]:find('^>') and depth < MAX_DEPTH) do
        if #inlines > 0 then inlines:insert(pandoc.LineBreak()) end
        local first = true
        if not lines[i]:find('http', 1, true) then
          inlines:extend(pandoc.Inlines((trim(lines[i]):gsub('%s+', ' '))))
          first = nil
        end
        for word in (first and lines[i] or ''):gmatch('%S+') do
          if not first then inlines:insert(pandoc.Space()) end
          first = false
          local url, rest = word:match('^<?(https?://[^<>"]*[^<>".,;:!?)%]])(.*)$')
          if url then
            inlines:insert(pandoc.Link(url, url))
            rest = rest:gsub('^>', '')
            if rest ~= '' then inlines:insert(pandoc.Str(rest)) end
          else
            inlines:insert(pandoc.Str(word))
          end
        end
        i = i + 1
      end
      blocks:insert(pandoc.Para(inlines))
    end
  end
  return blocks
end

local function read_plain(text, params)
  local lines = lines_of(text)
  if (params.format or ''):lower() == 'flowed' then -- RFC 3676: a line that ends with a space goes on in the next one
    local delsp, joined, open = (params.delsp or ''):lower() == 'yes', {}, false
    for _, line in ipairs(lines) do
      local quote, rest = line:match('^(>*)(.*)$')
      rest = rest:gsub('^ ', '')
      local soft = rest:find(' $') and rest ~= '-- '
      if soft and delsp then rest = rest:sub(1, -2) end
      if open == quote then joined[#joined] = joined[#joined] .. rest else joined[#joined + 1] = (quote ~= '' and quote .. ' ' or '') .. rest end
      open = soft and quote
    end
    lines = joined
  end
  return plain_blocks(lines, 0)
end

--- Many mails use tables only to place things on the screen. Keep the ones that hold data.
local function unwrap_layout_table(tbl)
  local rows = pandoc.List()
  for _, body in ipairs(tbl.bodies) do rows:extend(body.head); rows:extend(body.body) end
  rows:extend(tbl.foot.rows)
  if #tbl.colspecs > 1 and #rows > 0 then
    for _, row in ipairs(tbl.head.rows) do for _, cell in ipairs(row.cells) do if #cell.contents > 0 then return nil end end end
  end
  rows = pandoc.List(tbl.head.rows) .. rows
  local data = #tbl.colspecs > 1 and #rows > 1
  for _, row in ipairs(rows) do
    for _, cell in ipairs(row.cells) do
      for _, block in ipairs(cell.contents) do
        if block.t ~= 'Plain' and block.t ~= 'Para' and block.t ~= 'BulletList' and block.t ~= 'OrderedList' then data = false end
      end
      if #cell.contents > 3 then data = false end
    end
  end
  if data then return nil end
  local out = pandoc.List(tbl.caption.long)
  for _, row in ipairs(rows) do
    for _, cell in ipairs(row.cells) do
      for _, block in ipairs(cell.contents) do out:insert(block.t == 'Plain' and pandoc.Para(block.content) or block) end
    end
  end
  return out
end

local function is_blank(inlines)
  for _, x in ipairs(inlines) do
    if x.t ~= 'Space' and x.t ~= 'SoftBreak' and x.t ~= 'LineBreak' and not (x.t == 'Str' and x.text:gsub('\u{A0}', ''):gsub('\u{200B}', ''):gsub('\u{200C}', ''):gsub('\u{FEFF}', ''):gsub('\u{34F}', ''):gsub('\u{AD}', '') == '') then return false end
  end
  return true
end

local function set(words)
  local result = {}
  for word in words:gmatch('%S+') do result[word] = true end
  return result
end

-- Pandoc's HTML reader can load frames, embed files and pass on TeX. So it never sees the original:
-- the HTML is written anew with these tags and with the attributes in ATTRIBUTES, nothing else.
local TAGS = set [[a acronym address article aside b big blockquote br caption center cite code col colgroup dd del div dl dt em
  figcaption figure footer h1 h2 h3 h4 h5 h6 header hr i ins li main nav ol p pre s samp section small span strike strong
  sub sup table tbody td tfoot th thead tr tt u ul var
  math mi mn mo mrow msup msub msubsup mfrac msqrt mroot mtext munder mover munderover mtable mtr mtd semantics mstyle mspace mfenced]]
local INSTEAD = { form = 'div', details = 'div', summary = 'div', fieldset = 'div', legend = 'div', dialog = 'div', hgroup = 'div', search = 'div', menu = 'ul', dir = 'ul' }
local ATTRIBUTES = { td = set 'colspan rowspan align', th = set 'colspan rowspan align', ol = set 'start' }
local VOID = set 'br hr col'
-- These go together with everything inside
local DROP = set 'title script style svg iframe frameset noframes video audio canvas template noscript annotation annotation-xml select textarea xmp noembed'
local RAW = set 'title script style iframe noframes noscript textarea xmp noembed'
-- A new one of these ends the last one, unless there is one of the second list in between
local ENDS = {
  li = { set 'li', set 'ul ol' }, dt = { set 'dt dd', set 'dl' }, dd = { set 'dt dd', set 'dl' },
  td = { set 'td th caption colgroup', set 'table' }, th = { set 'td th caption colgroup', set 'table' },
  tr = { set 'tr caption colgroup', set 'table' }, tbody = { set 'tbody thead tfoot caption colgroup', set 'table' },
}
ENDS.thead, ENDS.tfoot = ENDS.tbody, ENDS.tbody
local BLOCK = set [[address article aside blockquote center dd div dl dt figcaption figure footer h1 h2 h3 h4 h5 h6 header hr li main nav ol p pre section table ul]]
local P = { set 'p', set 'td th li dd dt blockquote div section article aside header footer main nav figure table caption center' }
local TABLE_PART = set 'table caption colgroup thead tbody tfoot tr td th'
local MAX_OPEN = 200
local ENTITIES = { amp = '&', lt = '<', gt = '>', quot = '"', apos = "'", nbsp = ' ' }

local function unescape(text)
  return (text:gsub('&(#?)([%w]+);?', function(number, name)
    if number == '' then return ENTITIES[name] end
    local code = name:match('^[xX](%x+)$') and tonumber(name:sub(2), 16) or tonumber(name:match('^%d+$') or '')
    if code and code > 31 and code < 0x110000 and (code < 0xD800 or code > 0xDFFF) then return utf8.char(code) end
  end))
end

local function escape(text)
  return (text:gsub('[%c]', ' '):gsub('&', '&amp;'):gsub('<', '&lt;'):gsub('>', '&gt;'):gsub('"', '&quot;'))
end

local function last_find(text, what)
  local found, pos = 0, 0
  while true do
    pos = text:find(what, pos + 1, true)
    if not pos then return found end
    found = pos
  end
end

--- Reads the attributes from pos. Returns them and the position after the tag.
local function read_attributes(html, pos, last_quote)
  local list = {}
  while true do
    pos = html:find('[^%s/]', pos)
    if not pos then return list, #html + 1 end
    if html:sub(pos, pos) == '>' then return list, pos + 1 end
    local _, stop, name = html:find('^(=?[^%s/>=]*)', pos)
    local _, equals = html:find('^%s*=%s*', stop + 1)
    local value = ''
    pos = stop + 1
    if equals then
      pos = equals + 1
      local quote = html:sub(pos, pos)
      if (quote == '"' or quote == "'") and pos < last_quote[quote] then
        local close = html:find(quote, pos + 1, true)
        value, pos = html:sub(pos + 1, close - 1), close + 1
      else
        value = html:match('^[^%s>]*', pos)
        pos = pos + #value
      end
    end
    name = name:lower()
    if name ~= '' and list[name] == nil then list[name] = value end
  end
end

--- Writes the HTML anew: harmless tags only, all of them closed in the right order.
-- picture(attributes, sources) returns the HTML for a picture.
local function clean_html(html, picture, on_base, on_title)
  html = html:gsub('\r\n?', '\n'):gsub('%z', '')
  local lower = html:lower()
  local last_quote = { ['"'] = last_find(html, '"'), ["'"] = last_find(html, "'") }
  local last_close, upcoming = {}, {}
  local out, pos, sources, open, quotes = {}, 1, {}, {}, 0
  local function add(text) if text ~= '' then out[#out + 1] = text end end
  local function next_of(what, from)
    if not upcoming[what] or upcoming[what] < from then upcoming[what] = html:find(what, from, true) or math.huge end
    return upcoming[what]
  end
  --- Closes everything down to the nearest open tag in names, if no tag in limit is in between
  local function close(names, limit)
    for i = #open, 1, -1 do
      if names[open[i]] then
        for j = #open, i, -1 do
          add('</' .. open[j] .. '>')
          open[j] = nil
        end
        return
      end
      if limit[open[i]] then return end
    end
  end
  --- Text directly in a list gets an item of its own, or some versions of pandoc lose it
  local function item(name)
    local top = open[#open]
    local new = (top == 'ul' or top == 'ol') and name ~= 'li' and name ~= 'ul' and name ~= 'ol' and 'li' or top == 'dl' and name ~= 'dt' and name ~= 'dd' and 'dd'
    if new then
      add('<' .. new .. '>')
      open[#open + 1] = new
    end
  end
  local function add_text(text)
    if text:find('%S') then item() end
    add((text:gsub('>', '&gt;')))
  end
  while true do
    local lt = html:find('<', pos, true)
    if not lt then break end
    add_text(html:sub(pos, lt - 1))
    local slash, name = lower:match('^<(/?)([%a][^%s/>]*)', lt)
    if html:sub(lt, lt + 3) == '<!--' then
      local a, b = next_of('-->', lt + 2), next_of('--!>', lt + 2)
      if a == math.huge and b == math.huge then pos = lt + 4 else pos = a < b and a + 3 or b + 4 end
    elseif not name then
      if html:find('^<[!?/]', lt) then pos = (html:find('>', lt, true) or #html) + 1
      else item(); add('&lt;'); pos = lt + 1 end
    else
      local attributes
      attributes, pos = read_attributes(html, lt + 1 + #slash + #name, last_quote)
      name = INSTEAD[name] or name
      if slash == '' and DROP[name] then
        last_close[name] = last_close[name] or last_find(lower, '</' .. name)
        local depth, start, stop = 1, '<' .. name, '</' .. name
        local after = pos
        while depth > 0 and after <= last_close[name] do
          local c = lower:find(stop, after, true)
          local o = not RAW[name] and lower:find(start, after, true)
          if o and o < c then
            -- an inner tag of the same kind; one that closes itself does not count
            local tag_end = lower:find('>', o, true) or #lower
            if lower:sub(tag_end - 1, tag_end - 1) ~= '/' then depth = depth + 1 end
            after = o + #start
          else
            depth = depth - 1
            if name == 'title' then on_title(unescape(html:sub(pos, c - 1))) end
            after = (html:find('>', c, true) or #html) + 1
          end
        end
        if after > pos and html:sub(pos - 2, pos - 2) ~= '/' or RAW[name] then pos = after end
      elseif name == 'img' or name == 'image' then
        if slash == '' then item(); add(picture(attributes, sources)) end
      elseif name == 'picture' then sources = {}
      elseif name == 'source' then sources[#sources + 1] = attributes.srcset
      elseif name == 'base' then on_base(unescape(attributes.href or ''))
      elseif name == 'q' then
        if slash == '' then item(); quotes = quotes + 1; add('“')
        elseif quotes > 0 then quotes = quotes - 1; add('”') end
      elseif TABLE_PART[name] and name ~= 'table' and not pandoc.List(open):includes('table') then
        add(' ') -- a cell without a table: browsers ignore the tag
      elseif TAGS[name] and slash == '/' then
        close({ [name] = true }, TABLE_PART[name] and {} or TABLE_PART)
      elseif TAGS[name] then
        if BLOCK[name] then close(P[1], P[2]) end
        if ENDS[name] then close(ENDS[name][1], ENDS[name][2]) end
        item(name)
        if VOID[name] or #open < MAX_OPEN then
          local tag = '<' .. name
          if name == 'a' and attributes.href then
            local href = unescape(attributes.href):gsub('^[%s%c]+', '')
            local scheme = href:match('^(%a[%w+.-]*):')
            if scheme and set('http https mailto ftp tel')[scheme:lower()] or not scheme and href ~= '' and href:sub(1, 1) ~= '#' then
              tag = tag .. ' href="' .. escape(href) .. '"'
            end
          end
          for key in pairs(ATTRIBUTES[name] or {}) do
            local value = attributes[key] and attributes[key]:match('^%s*(%w+)%s*$')
            if value and key:find('span$') then value = value:find('^%d+$') and #value < 4 and tonumber(value) <= 100 and value end
            if value and #value < 8 then tag = tag .. ' ' .. key .. '="' .. value .. '"' end
          end
          add(tag .. '>')
          if not VOID[name] then open[#open + 1] = name end
        end
      end
    end
  end
  add_text(html:sub(pos))
  for i = #open, 1, -1 do add('</' .. open[i] .. '>') end
  return table.concat(out)
end

--- HTML -> document. ctx.images: addresses of the pictures in the file
local function read_html(html, ctx, part, opts)
  local base, missing = part.location, 0
  local function on_base(href)
    if href ~= '' and not ctx.based then base = resolve(part.location, href); ctx.based = true end
  end
  local function find_picture(address)
    local src = unescape(address):gsub('%s+', '')
    if src:find('^[dD][aA][tT][aA]:') then return store_data_uri(src) end
    local id, found = src:match('^[cC][iI][dD]:(.*)$'), nil
    if id then
      found = ctx.images['cid:' .. id] or ctx.images['cid:' .. unescape_url(id)]
    else
      local url = resolve(base, src)
      found = ctx.images[url] or ctx.images[url:gsub('#.*$', '')] or ctx.images[unescape_url(url)] or ctx.images[src] or ctx.images[unescape_url(src)]
    end
    local path = found and store(ctx.data, found, image_type(found))
    if path then found.used = true end
    return path
  end
  local function picture(attributes, sources)
    local path = attributes.src and find_picture(attributes.src)
    local sets = pandoc.List({ attributes.srcset })
    sets:extend(sources)
    for _, srcset in ipairs(sets) do
      for address in srcset:gmatch('%s*(%S+)[^,]*,?') do
        path = path or find_picture(address:gsub(',$', ''))
      end
    end
    local alt = escape(unescape(attributes.alt or ''))
    if not path then
      missing = missing + 1
      return alt
    end
    local tag = '<img src="' .. path .. '" alt="' .. alt .. '"'
    for _, key in ipairs({ 'width', 'height' }) do
      local size = (attributes[key] or ''):match('^%s*(%d+%%?)')
      if size and #size < 7 then tag = tag .. ' ' .. key .. '="' .. size .. '"' end
    end
    return tag .. '>'
  end

  local function on_title(text)
    text = trim((text:gsub('[%s%c]+', ' ')))
    if text ~= '' and not ctx.title then ctx.title = pandoc.Inlines(text) end
  end
  local clean = clean_html(html, picture, on_base, on_title)
  local ok, doc = pcall(pandoc.read, clean, 'html-native_divs-native_spans-raw_html-raw_tex', opts)
  if not ok then
    warn('pandoc could not read the formatted text, so it comes without its format')
    return pandoc.Pandoc(read_plain(unescape(clean:gsub('</?[phdlt][^>]*>', '\n\n'):gsub('<br>', '\n'):gsub('<[^>]*>', '')), {}))
  end
  if html:find('<[tT][aA][bB]') then doc = doc:walk({ Table = unwrap_layout_table }) end
  doc = doc:walk({
    Link = function(link) if is_blank(link.content) then return {} end end,
    Para = function(p) if is_blank(p.content) then return {} end end,
    Plain = function(p) if is_blank(p.content) then return {} end end,
  })
  if missing > 0 then
    warn(missing .. (missing == 1 and ' picture is' or ' pictures are') .. ' not in the file and left out (nothing is loaded from the internet)')
  end
  return doc
end

---------------------------------------------------------------- Message -> document

local render, blocks_of

local function collect_images(part, ctx)
  if part.parts then
    for _, child in ipairs(part.parts) do collect_images(child, ctx) end
  elseif image_type(part) then
    ctx.all:insert(part)
    if part.id then ctx.images['cid:' .. part.id] = ctx.images['cid:' .. part.id] or part end
    if part.location then ctx.images[part.location] = ctx.images[part.location] or part end
  end
end

local TEXT = { ['text/html'] = 'html', ['application/xhtml+xml'] = 'html', ['text/plain'] = 'plain', ['text/enriched'] = 'plain',
  ['message/delivery-status'] = 'plain', ['text/rfc822-headers'] = 'plain' }
local SIGNATURE = set 'application/pkcs7-signature application/x-pkcs7-signature application/pgp-signature'

local function has_text(part)
  if part.parts then
    for _, child in ipairs(part.parts) do if has_text(child) then return true end end
    return false
  end
  return not part.attachment and TEXT[part.type]
end

local function picture(part, ctx)
  local path = store(ctx.data, part, image_type(part))
  part.used = true
  return path and pandoc.List({ pandoc.Para({ pandoc.Image({}, path, '') }) }) or pandoc.List()
end

--- Remembers a part that is not shown
local function mention(part, ctx)
  if part.parts then
    for _, child in ipairs(part.parts) do mention(child, ctx) end
  elseif not SIGNATURE[part.type] then
    ctx.attachments:insert(part.name or part.type)
  end
end

function blocks_of(part, ctx, opts)
  local kind = part.type
  if kind == 'multipart/alternative' and part.parts then
    -- The last version is the richest one. Take an earlier one only if there is nothing in it.
    local chosen, out
    for rich = 1, 2 do
      for i = #part.parts, 1, -1 do
        local child = part.parts[i]
        if not chosen and has_text(child) and (rich == 2 or child.parts or TEXT[child.type] == 'html') then
          out = blocks_of(child, ctx, opts)
          if #out > 0 then chosen = child end
        end
      end
    end
    for _, child in ipairs(part.parts) do
      if child ~= chosen and not has_text(child) and not image_type(child) then mention(child, ctx) end
    end
    return out or pandoc.List()
  elseif kind == 'multipart/related' and part.parts then
    local start = part.params.start and part.params.start:match('^%s*<?(.-)>?%s*$')
    local root
    for _, child in ipairs(part.parts) do if start and child.id == start then root = child end end
    for _, child in ipairs(part.parts) do if not root and has_text(child) then root = child end end
    local out = root and blocks_of(root, ctx, opts) or pandoc.List()
    for _, child in ipairs(part.parts) do
      if child ~= root and not image_type(child) then
        if child.parts then out:extend(blocks_of(child, ctx, opts)) else mention(child, ctx) end
      end
    end
    return out
  elseif part.parts then
    if kind == 'multipart/encrypted' then
      warn('the message is encrypted')
      return pandoc.List({ pandoc.Para({ pandoc.Emph('This message is encrypted.') }) })
    end
    local out = pandoc.List()
    for _, child in ipairs(part.parts) do out:extend(blocks_of(child, ctx, opts)) end
    return out
  elseif part.message then
    local doc = render(part.message, part.data or ctx.data, opts)
    local out = pandoc.List({ pandoc.HorizontalRule() })
    local head = pandoc.List()
    for _, key in ipairs({ 'title', 'author', 'date' }) do
      if doc.meta[key] then
        if #head > 0 then head:insert(pandoc.LineBreak()) end
        head:extend(key == 'title' and { pandoc.Strong(doc.meta[key]) } or doc.meta[key])
      end
    end
    if #head > 0 then out:insert(pandoc.Para(head)) end
    out:extend(doc.blocks)
    return out
  elseif has_text(part) then
    local text = content(ctx.data, part)
    text = to_utf8(text, part.params.charset or (TEXT[kind] == 'html' and text:sub(1, 2048):match('[cC][hH][aA][rR][sS][eE][tT]%s*=%s*["\']?([%w_-]+)')))
    text = text:gsub('^\u{FEFF}', ''):gsub('%z', '')
    if kind == 'text/enriched' then text = text:gsub('<<', '\1'):gsub('</?%a[%w-]*>', ''):gsub('\1', '<') end
    if TEXT[kind] == 'plain' then return read_plain(text, part.params) end
    local doc = read_html(text, ctx, part, opts)
    return doc.blocks
  elseif image_type(part) then
    if part.id and not part.attachment and ctx.html then return pandoc.List() end -- shown where the text uses it, or at the end
    return picture(part, ctx)
  else
    mention(part, ctx)
  end
  return pandoc.List()
end

local function header_text(headers, name)
  local value = headers[name] and trim(decode_words(headers[name]))
  if value and value ~= '' then return pandoc.Inlines(value) end
end

function render(root, data, opts)
  local ctx = { data = data, images = {}, all = pandoc.List(), attachments = pandoc.List() }
  collect_images(root, ctx)
  local function any_html(part)
    if part.parts then for _, child in ipairs(part.parts) do if any_html(child) then return true end end end
    return TEXT[part.type] == 'html'
  end
  ctx.html = any_html(root)
  local h, page = root.headers, root.headers['snapshot-content-location']
  local from = (h.from or ''):lower()
  local saved = page or ((root.type == 'multipart/related' or TEXT[root.type] == 'html')
    and (not h.from and not h.to or from:find('^["<%s]*saved by') or from:find('^["<%s]*gespeichert von')))
  local blocks = blocks_of(root, ctx, opts)

  local meta = {}
  meta.title = header_text(h, 'subject') or ctx.title
  if not saved then
    meta.author = header_text(h, 'from')
    meta.to = header_text(h, 'to')
    meta.cc = header_text(h, 'cc')
    -- Pictures that were sent along but do not appear in the text
    for _, part in ipairs(ctx.all) do
      if not part.used then blocks:extend(picture(part, ctx)) end
    end
    if #ctx.attachments > 0 then
      meta.attachments = pandoc.MetaList(ctx.attachments:map(function(name) return pandoc.MetaInlines(pandoc.Inlines(name)) end))
      blocks:insert(pandoc.Para(pandoc.Inlines('Attachments: ' .. table.concat(ctx.attachments, ', '))))
    end
  end
  if h.date then meta.date = pandoc.Inlines(iso_date(decode_words(h.date))) end
  if page then meta.url = pandoc.Inlines(pandoc.Str(page)) end
  return pandoc.Pandoc(blocks, meta)
end

if PANDOC_VERSION < '3.0' then
  function Reader() error('mime.lua needs pandoc 3.0 or newer', 0) end
end

function ByteStringReader(input, opts)
  local data = tostring(input)
  if not data:find('\n', 1, true) then data = data:gsub('\r', '\n') end -- very old Mac files
  local first = data:find('^\u{FEFF}') and 4 or 1
  first = data:find('%S', first) or first
  local root = parse_part(data, first, #data, 0)
  if root.count == 0 then error('mime.lua: this does not look like an email or a saved web page (.eml, .mhtml)', 0) end
  return render(root, data, opts)
end
