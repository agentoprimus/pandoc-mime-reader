"""Messages that try to load things from the internet, read local files, write files or run TeX; and messages with an unusual structure.
python3 tests/hostile.py [path of pandoc]. The cases come from an outside review."""
import atexit
import base64
import http.server
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import zipfile

here = os.path.dirname(os.path.abspath(__file__))
PANDOC = sys.argv[1] if len(sys.argv) > 1 else 'pandoc'
READER = os.path.join(here, '..', 'mime.lua')
top = tempfile.mkdtemp()
atexit.register(shutil.rmtree, top, ignore_errors=True)
work = os.path.join(top, 'a', 'b', 'c')
os.makedirs(work)
os.chdir(work)
with open('secret.txt', 'w') as f:
    f.write('TOPSECRET42')
SECRETS = (b'TOPSECRET42', base64.b64encode(b'TOPSECRET42'))
bad = n = 0
hits = []


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        hits.append(self.path)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'REMOTE')

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(('127.0.0.1', 18096), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
U = 'http://127.0.0.1:18096/'
FILE = os.path.join(work, 'secret.txt')


def check(name, got, want):
    global bad, n
    n += 1
    if got != want:
        bad += 1
        print('FAIL', name, '\n  got ', repr(got)[:500], '\n  want', repr(want)[:500])


def write(text, name='m.eml'):
    with open(name, 'wb') as f:
        f.write(text if isinstance(text, bytes) else text.encode())


def run(*args):
    r = subprocess.run([PANDOC, '-f', READER, 'm.eml', *args], capture_output=True, timeout=60)
    return r.returncode, r.stdout.decode(), r.stderr.decode()


TOP = 'From: a@example.org\nSubject: S\n'


def html(body):
    return 'Content-Type: text/html; charset=utf-8\n\n' + body + '\n'


def multi(kind, *parts):
    b = 'b%d' % abs(hash((kind, parts)))
    return 'Content-Type: multipart/%s; boundary=%s\n\n' % (kind, b) + ''.join('--%s\n%s\n' % (b, p) for p in parts) + '--%s--\n' % b


def png(extra='', data=b'\x89PNG\r\n\x1a\nxxxx'):
    return 'Content-Type: image/png\nContent-Transfer-Encoding: base64\n' + extra + '\n' + base64.b64encode(data).decode() + '\n'


subprocess.run([PANDOC, '-f', 'html', '-t', 'plain'], input=('<iframe src="%scontrol"></iframe>' % U).encode(), capture_output=True)
print('control: pandoc itself loaded', hits)

# Every tag with every attribute that can hold an address
attacks = {}
for tag in ('iframe frame frameset embed object video audio source track input link script svg image img h1 h3 p pre code span div section table tr td th tbody thead caption '
            'figure q blockquote mark kbd samp var em aside main dfn bdo sup li ul a base meta style math applet template noscript custom-tag o:p v:imagedata').split():
    for where in (U + tag, FILE, 'file://' + FILE):
        attributes = ' '.join('%s="%s"' % (k, where) for k in 'src data-src poster data href xlink:href data-background-image background srcset content action cite longdesc'.split())
        attacks[tag + ' ' + where] = '<table><tr><td>1</td><td><%s %s>x</%s></td></tr><tr><td>1</td><td>2</td></tr></table><%s %s>x</%s>' % ((tag, attributes, tag) * 2)
for i, frame in enumerate(('<\niframe src=%s></iframe>', '<iframe/src=%s></iframe>', '<\0iframe src=%s></iframe>', '<if\0rame src=%s></iframe>', '<\u0130frame src=%s></\u0130frame>', '<html:iframe src=%s></html:iframe>',
                           '<\riframe src=%s></\riframe>', '<i\rframe src=%s></i\rframe>', '<!--><iframe src=%s></iframe>-->', '<!-- --!><iframe src=%s></iframe>', '<a title="<iframe src=%s></iframe>">x</a>',
                           '<a title=\'"\' x="><iframe src=%s></iframe>', '<svg><desc><iframe src=%s></iframe></desc></svg>', '<xmp></xmp><iframe src=%s></iframe>', '<script></script ><iframe src=%s></iframe>',
                           '<title></title><iframe src=%s></iframe>', '&lt;iframe src=%s&gt;&lt;/iframe&gt;', '<<iframe src=%s></iframe>', '<i<iframe src=%s></iframe>frame src=x>', '<iframe src=%s')):
    attacks['frame %d' % i] = frame % (U + 'f%d' % i)
attacks['css'] = '<style>@import url(%scss);</style><p style="background:url(%scss2)">x</p>' % (U, U)
svg = '<svg xmlns="http://www.w3.org/2000/svg" width="9" height="9"><image href="%ssvg"/><image href="%s"/></svg>' % (U, FILE)
attacks['svg as data'] = '<img src="data:image/svg+xml;base64,%s">' % base64.b64encode(svg.encode()).decode()
attacks['data with a path'] = ''.join('<img src="data:%s">' % x for x in ('image/png;base64,cHJpbnQgImhlbGxvIgo=;.lua+%2f%2e%2e%2f%2e%2e%2fc%2elua', 'image/png;base64,cHJpbnQgImhlbGxvIgo=;.lua+%252f%252e%252e%252fb%252elua',
                                                                         'image/../../../x;base64,cHJp', 'text/html;base64,cHJp', 'image/png,abc', 'image/png;x=../../y;base64,cHJp'))
OUTPUTS = [['-t', 'html', '-s', '--embed-resources', '-o', 'o.html'], ['-t', 'markdown', '--extract-media=media', '-o', 'o.md']]
hits.clear()
for name, body in attacks.items():
    write(TOP + html('<p>before</p>' + body))
    for args in OUTPUTS:
        hits.clear()
        code = run(*args)[0]
        with open(args[-1], 'rb') as f:
            data = f.read()
        # A link may still show the address of a file, but not what is in it
        check(name + ' -> ' + args[1], [code, hits, any(x in data for x in SECRETS)], [0, [], False])
write(TOP + html('<p>x</p>' + ''.join(attacks.values())))
for kind in ('docx', 'odt', 'epub', 'latex', 'revealjs'):
    hits.clear()
    code = run('-t', kind, '-o', 'o.' + kind)[0]
    if kind in ('docx', 'odt', 'epub'):
        with zipfile.ZipFile('o.' + kind) as z:
            data = b''.join(z.read(x) for x in z.namelist())
    else:
        with open('o.' + kind, 'rb') as f:
            data = f.read()
    check('all attacks together -> ' + kind, [code, hits, any(x in data for x in SECRETS)], [0, [], False])
outside = [os.path.join(p, x) for p, _, files in os.walk(top) for x in files if not p.startswith(work)]
odd = [x for p, _, files in os.walk(os.path.join(work, 'media')) for x in files if not x.endswith(('.png', '.svg', '.svgz'))]
check('no file outside the folder, no odd file inside', [outside, odd], [[], []])

TEX = '\\input{/etc/passwd}'
write('From: a@example.org\nSubject: ' + TEX + '\n' + html(''.join(('<script type="math/tex">', TEX, '</script><span class="math inline">', TEX, '</span><math><semantics><mi>', TEX, '</mi><annotation encoding="application/x-tex">', TEX,
      '</annotation></semantics></math><math alttext="', TEX, '"><mtext>', TEX, '</mtext><mo>', TEX, '</mo><mn>', TEX, '</mn></math><p>$', TEX, '$ ', TEX, '</p><code class="{=latex}">', TEX, '</code>'))))
check('no TeX command gets through', TEX in run('-t', 'latex', '-s')[1], False)
write(TOP + '\n' + TEX + ' $' + TEX + '$\n')
check('nor from plain text', TEX in run('-t', 'latex')[1], False)
write(TOP + html('<math><mfrac><mi>a</mi><mi>b</mi></mfrac></math>'))
check('formulas still work', '\\frac{a}{b}' in run('-t', 'latex')[1], True)

# Nothing gets lost
INNER = 'From: b@example.org\nSubject: INNER\n\nINNERBODY\n'
PDF = 'Content-Type: application/pdf; name=a.pdf\n\nx\n'


def out(text):
    write(text)
    return run('-t', 'markdown', '--wrap=none')[1].strip()


picture = '![](data:' if 'data:' in out(TOP + multi('related', html('<img src="cid:q">'), png('Content-ID: <q>\n'))) else '![]('
check('text, picture, text', [x[:len(picture)] for x in out(TOP + multi('mixed', '\nBEFORE', png('Content-Disposition: inline\n'), '\nAFTER')).split('\n\n')], ['BEFORE'[:len(picture)], picture, 'AFTER'[:len(picture)]])
check('PDF inside related', out(TOP + multi('related', html('<p>H</p>'), PDF)), 'H\n\nAttachments: a.pdf')
check('parts without a name', out(TOP + multi('mixed', '\nT', 'Content-Type: application/x-thing\n\nx')), 'T\n\nAttachments: application/x-thing')
check('calendar only', out(TOP + 'Content-Type: text/calendar\n\nBEGIN:VCALENDAR'), 'Attachments: text/calendar')
check('calendar next to the text', out(TOP + multi('alternative', '\nplain', html('<p>rich</p>'), 'Content-Type: text/calendar\n\nx')), 'rich\n\nAttachments: text/calendar')
check('delivery report', 'Status: 5.0.0' in out(TOP + multi('report', '\nfailed', 'Content-Type: message/delivery-status\n\nStatus: 5.0.0')), True)
check('empty HTML version', out(TOP + multi('alternative', '\nPLAIN', html('<div></div>'))), 'PLAIN')
check('attached mail in base64', 'INNERBODY' in out(TOP + multi('mixed', '\nT', 'Content-Type: message/rfc822\nContent-Transfer-Encoding: base64\n\n' + base64.b64encode(INNER.encode()).decode())), True)
check('signature is no attachment', out(TOP + multi('signed', '\nT', 'Content-Type: application/pkcs7-signature; name=smime.p7s\n\nx')), 'T')
check('old Mac line ends', out((TOP + '\nBODY\nx').replace('\n', '\r')), 'BODY\\\nx')
check('scripts and styles go with their text', out(TOP + html('<style>p{}</style><p>A<script>if (a < b) "</p>"</script>B</p><!-- x --><svg><text>no</text></svg><p>C')), 'AB\n\nC')
check('signs in the text', out(TOP + html('<p>1 < 2 && 3 > 2 &amp; &lt;b&gt; "q" &euro; caf&eacute;</p>')), '1 \\< 2 && 3 \\> 2 & \\<b\\> \\"q\\" € café')
check('links', out(TOP + html('<a href="https://e.org/?a=1&amp;b=2">x</a> <a href="javascript:alert(1)">y</a> <a href="mailto:a@b.c">z</a>')), '[x](https://e.org/?a=1&b=2) y [z](mailto:a@b.c)')
check('caption of an unwrapped table', out(TOP + html('<table><caption>CAP</caption><tr><td>one</td></tr></table>')), 'CAP\n\none')

check('damaged and rare tags', [run('-t', 'plain')[0] for x in ('<q>x', '<mark>x', '<kbd><p>x', '<dfn>x</p>', '<abbr><td>x', '<mark><span>hi</span></mark>', '<table><li><td>x</ul>', '</table></p><tr>x') if write(TOP + html(x)) is None], [0] * 8)
check('quotes', out(TOP + html('<p>a <q>b</q> c')), 'a "b" c')
check('text around forms and folded text', out(TOP + html('before<form>text</form>after<details><summary>S</summary>D</details>')).split(), ['before', 'text', 'after', 'S', 'D'])
check('text in the head, in object, between embeds, after a damaged comment', out(TOP + html('<html><head><title>T</title><p>one</p></head><body><object>two</object><embed>three<embed><p>four<!-- x --!>five</body></html>')).split(), ['one', 'twothree', 'fourfive'])
check('list without closing tags', out(TOP + html('<ul><li>a<li>b<ul><li>c</ul><li>d</ul>e')).split(), ['-', 'a', '-', 'b', '-', 'c', '-', 'd', 'e'])
check('table without closing tags', [x in out(TOP + html('<table><tr><th>H1<th>H2<tr><td>c1<td>c2</table><p>after')) for x in ('H1', 'H2', 'c1', 'c2', '\n\nafter')], [True] * 5)
write('From: Mail Delivery System\nTo: x@example.org\nSubject: S\n' + multi('related', html('<p>H</p>'), PDF))
check('sender without an address', [run('-t', 'markdown', '-s')[1].count(x) for x in ('author: Mail Delivery System', 'to: ', 'Attachments: a.pdf')], [1, 1, 1])
write('MIME-Version: 1.0\n' + html('<title>The  title</title><p>x</p>'))
check('title of a page without a subject', 'title: The title' in run('-t', 'markdown', '-s')[1], True)

PAGE = 'Subject: P\n%s' + 'MIME-Version: 1.0\n'
word = PAGE % '' + multi('related', 'Content-Location: file:///C:/D1/doc.htm\n' + html('<p>T</p><img src="doc_files/image001.png">'), png('Content-Location: file:///C:/D1/doc_files/image001.png\n'))
check('page saved by Word', out(word).count(picture), 1)
ie = PAGE % 'From: "Saved by Windows Internet Explorer 8"\n' + multi('related', 'Content-Location: http://e.org/a/i.htm\n' + html('<p>T</p><img src="p.png">'), png('Content-Location: http://e.org/a/p.png\n'), png('Content-Location: http://e.org/css.png\n'))
check('page saved by Internet Explorer: no pictures of the design', out(ie).count(picture), 1)
sets = PAGE % 'Snapshot-Content-Location: https://e.org/a/\n' + multi('related', 'Content-Location: https://e.org/a/\n' + html('<picture><source srcset="x.webp 1x, big.png 2x"><img src="small.png"></picture>'), png('Content-Location: https://e.org/a/big.png\n'))
check('picture with several sizes', out(sets).count(picture), 1)

# Speed
for name, text in {'spaces in quoted-printable': 'Content-Transfer-Encoding: quoted-printable\n\n' + ' ' * 300000 + 'x', 'spaces in a header': 'X: a' + ' ' * 300000 + 'b\n\nx', 'semicolons': 'Content-Type: text/plain' + ' ;' * 20000 + '\n\nx',
                   'nested lists': html('<ul><li>' * 60 + 'x'), 'nested tables': html('<table><tr><td>' * 40 + 'x'), 'very deep': html('<div><b>' * 20000 + 'x'), 'huge cell': html('<table><tr><td colspan=9999999 rowspan=9999999>x</td></tr></table>'), 'open tags': html('<base ' * 50000), 'open quotes': html('<a href="' * 30001), 'comments': html('<!--' * 50000), 'open scripts': html('<svg>' * 30000), 'less-than signs': html('<' * 200000),
                   'thousands of parts': multi('mixed', *['\nx %d' % i for i in range(3000)]),
                   'pictures of the same name': multi('related', html('<img src="cid:1">'), *[png('Content-ID: <%d>\nContent-Disposition: inline; filename=image.png\n' % i) for i in range(1500)])}.items():
    write(TOP + text)
    start = time.time()
    try:
        code = run('-t', 'plain')[0]
    except subprocess.TimeoutExpired:
        code = 'timeout'
    took = time.time() - start
    check('%s (%.1f s)' % (name, took), [code, took < 15], [0, True])
print(n - bad, 'of', n, 'ok (hostile and unusual messages)')
sys.exit(bad > 0)
