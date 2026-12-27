--[[ Random damaged HTML: pandoc lua tests/random.lua [number of cases] [seed]
Checks what the reader hands to pandoc: only harmless tags and attributes, closed in the right order.
Also that pandoc can read it and that no word gets lost. ]]
local here = (arg[0] or ''):gsub('[^/]*$', '')
local count, seed = tonumber(arg[1] or 20000), tonumber(arg[2] or 1)
math.randomseed(seed)
local pick = function(list) return list[math.random(#list)] end

local function words(text)
  local list = {}
  for w in text:gmatch('%S+') do list[#list + 1] = w end
  return list
end
local GOOD = {}
for _, w in ipairs(words [[a acronym address article aside b big blockquote br caption center cite code col colgroup dd del div dl dt em figcaption figure
  footer h1 h2 h3 h4 h5 h6 header hr i ins li main nav ol p pre s samp section small span strike strong sub sup table tbody td tfoot th thead tr tt u ul var
  math mi mn mo mrow msup msub msubsup mfrac msqrt mroot mtext munder mover munderover mtable mtr mtd semantics mstyle mspace mfenced img]]) do GOOD[w] = true end
local GOOD_ATTRIBUTES = { a = 'href', td = 'colspan rowspan align', th = 'colspan rowspan align', ol = 'start', img = 'src alt width height' }
local EMPTY = { br = true, hr = true, col = true, img = true }

local function problem(html)
  local open, pos = {}, 1
  while true do
    local lt = html:find('<', pos, true)
    if html:sub(pos, (lt or 0) - 1):find('>', 1, true) then return 'stray >' end
    if not lt then break end
    local slash, name, rest, stop = html:match('^<(/?)([a-z0-9]+)([^<>]*)>()', lt)
    if not name then return 'stray <' end
    if not GOOD[name] then return 'tag ' .. name end
    if slash == '/' then
      if table.remove(open) ~= name or rest ~= '' then return 'wrong end of ' .. name end
    else
      if not EMPTY[name] then open[#open + 1] = name end
      local left = rest:gsub(' ([a-z]+)="([^"]*)"', function(key, value)
        if not (' ' .. (GOOD_ATTRIBUTES[name] or '') .. ' '):find(' ' .. key .. ' ', 1, true) then return nil end
        if key == 'src' and not value:find('^[%w_-]+%.%a+$') and not value:find('^data:image/[%w+.-]+;base64,[%w+/=]+$') then return nil end
        if key == 'href' then
          local scheme = value:lower():match('^[%s%c]*([%w+.-]+):')
          if scheme and not ({ http = 1, https = 1, mailto = 1, ftp = 1, tel = 1 })[scheme] then return nil end
        end
        return ''
      end)
      if left ~= '' then return 'attributes ' .. rest end
    end
    pos = stop
  end
  if #open > 0 then return 'not closed: ' .. table.concat(open, ' ') end
end

local real, seen, failed = pandoc.read, nil, false
pandoc.read = function(html, ...)
  seen = html
  local ok, doc = pcall(real, html, ...)
  if not ok then failed = true; error(doc, 0) end
  return doc
end
dofile(here .. '../mime.lua')

local SAFE = words [[a abbr b big blockquote body br caption center code dd details div dl dt em fieldset font form h1 h2 head html i kbd li mark o:p ol p pre q small span
  strong sub summary sup table tbody td tfoot th thead tr tt u ul button label dialog embed object x-y]]
local BAD = words [[iframe IFRAME html:iframe frame frameset script style svg object embed video audio source img picture title base link meta math annotation semantics
  mi textarea select option noscript template xmp plaintext input İframe]]
local ATTRIBUTES = words [[src href srcset data style class id onload colspan rowspan align start width alt poster data-src content title xlink:href]]
local VALUES = { 'http://127.0.0.1:9/x', '/etc/passwd', 'file:///etc/passwd', 'javascript:alert(1)', '\1javascript:x', 'java\nscript:x', 'data:image/png;base64,iVBORw0KGgo=', 'data:image/png;base64,AA;.lua+%2f..%2fx',
  'data:text/html;base64,AAAA', 'cid:a', '3', '9999999', '-1', '0', '"', "'", '<b>', '>', '&quot;><iframe src=x>', 'a b', '', '%s', '&#1;javascript:x', '\u{1F600}', '\\input{x}' }
local ODD = { '<', '>', '</', '<!--', '-->', '--!>', '<!-->', '<!', '<?', '/>', '"', "'", '&', '&lt;', '&#60;', '&#0;', '\0', '\r', '\n', '\t', '=', '\u{A0}', '\u{130}', ']]>', '<![CDATA[', '\27', '`', '$x$', '\\' }

local bad, crashed, lost = 0, 0, 0
local function report(what, html)
  bad = bad + 1
  if bad <= 5 then print('FAIL ' .. what .. '\n  ' .. string.format('%q', html):sub(1, 400)) end
end
local function convert(html)
  seen, failed = nil, false
  return pcall(ByteStringReader, 'From: a@example.org\nSubject: S\nContent-Type: text/html; charset=utf-8\n\n' .. html, pandoc.ReaderOptions({}))
end

-- Part 1: anything
for _ = 1, count do
  local t = {}
  for _ = 1, math.random(1, 14) do
    local kind = math.random(10)
    if kind <= 2 then t[#t + 1] = pick(ODD)
    elseif kind <= 3 then t[#t + 1] = 'w' .. #t .. ' '
    else
      local tag = pick({ '<', '<', '<', '</' }) .. pick(math.random(2) == 1 and BAD or SAFE)
      for _ = 1, math.random(0, 3) do
        local q = pick({ '"', "'", '', '"' })
        tag = tag .. pick({ ' ', ' ', '\n', '/', '\t', '' }) .. pick(ATTRIBUTES) .. pick({ '=', '=', ' = ', '' }) .. q .. pick(VALUES) .. pick({ q, q, q, '' })
      end
      t[#t + 1] = tag .. pick({ '>', '>', '>', '>', '/>', '' })
    end
  end
  local html = table.concat(t)
  local ok, err = convert(html)
  if not ok then report('error ' .. tostring(err):sub(1, 200), html)
  elseif seen and problem(seen) then report(problem(seen), html) end
  if failed then crashed = crashed + 1; if crashed <= 3 then print('pandoc could not read ' .. string.format('%q', seen):sub(1, 300)) end end
end

-- Part 2: only harmless tags in any order. Every word must stay.
for _ = 1, count do
  local t, n = {}, 0
  for _ = 1, math.random(2, 12) do
    n = n + 1
    t[#t + 1] = pick({ '<', '<', '<', '</' }) .. pick(SAFE) .. '>w' .. n .. 'w'
  end
  local html = table.concat(t)
  local ok, doc = convert(html)
  if not ok then report('error', html)
  else
    if failed then crashed = crashed + 1; if crashed <= 3 then print('pandoc could not read ' .. string.format('%q', seen):sub(1, 300)) end end
    local text = pandoc.write(doc, 'native')
    for i = 1, n do
      if not text:find('w' .. i .. 'w', 1, true) then
        lost = lost + 1
        if lost <= 8 then print('LOST w' .. i .. 'w ' .. html .. '\n   ' .. seen) end
        break
      end
    end
  end
end
print(string.format('%d cases, %d wrong, %d not readable by pandoc, %d with lost words, pandoc %s', 2 * count, bad, crashed, lost, tostring(PANDOC_VERSION)))
-- pandoc 3.0 loses a word in about 1 of 10,000 cases (cells without rows)
os.exit(bad + crashed == 0 and (lost == 0 or PANDOC_VERSION < '3.1'))
