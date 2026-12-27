"""All tests: python3 tests/run.py [path of pandoc]"""
import atexit
import glob
import http.server
import os
import re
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
folder = tempfile.mkdtemp()
atexit.register(shutil.rmtree, folder, ignore_errors=True)
subprocess.run([sys.executable, os.path.join(here, 'make.py'), folder], check=True)
os.chdir(folder)
bad = n = 0


def check(name, got, want):
    global bad, n
    n += 1
    if got != want:
        bad += 1
        print('FAIL', name, '\n  got ', repr(got)[:600], '\n  want', repr(want)[:600])


def run(*args):
    r = subprocess.run([PANDOC, '-f', READER, *args], capture_output=True)
    return r.returncode, r.stdout.decode(), r.stderr.decode()


def md(name):
    return run(name + '.eml', '-t', 'markdown', '--wrap=none')[1].strip()


def plain(name):
    return run(name + '.eml', '-t', 'plain', '--wrap=none')


def meta(name, key):
    with open('m.tpl', 'w') as f:
        f.write('$for(' + key + ')$$' + key + '$$sep$|$endfor$')
    return run(name + '.eml', '-t', 'plain', '--wrap=none', '--template', 'm.tpl')[1].strip()


hits = []


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        hits.append(self.path)
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'x')

    def log_message(self, *args):
        pass


server = http.server.ThreadingHTTPServer(('127.0.0.1', 18095), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()

version = subprocess.run([PANDOC, '--version'], capture_output=True).stdout.decode().split('\n')[0]
OLD = tuple(int(x) for x in version.split()[1].split('.'))[:3] < (3, 8, 3)  # pictures become data: addresses


def names(text):
    """In old versions, compares only that there is a picture"""
    return re.sub(r'\((data:image/png;base64,[^)]*|[\w-]+\.png)\)', '(picture)', text) if OLD else text


FULL = 'Hello **Zoë** ünï\n\n![red](photo.png)\n\nafter\n\n![](photo-2.png)\n\n![](green.png)\n\nAttachments: Rechnung März.pdf'
check('text, two pictures of the same name, attached picture', names(md('full')), names(FULL))
check('the same with CRLF', names(md('full-crlf')), names(FULL))
check('folded subject', meta('full', 'title'), 'Grüße aus Łódź — a long subject that has to be folded because it goes on and on, naïve café')
check('author', meta('full', 'author'), 'Zoë Müller <zoe@example.org>')
check('date', meta('full', 'date'), '2026-12-26')
check('attachments', meta('full', 'attachments'), 'Rechnung März.pdf')
check('subject cut inside a letter', meta('split', 'title'), 'Grüße and café x')
check('two-digit year', meta('split', 'date'), '1999-01-01')
check('plain text', md('plain'), 'Hi,\n\nsee <https://example.org/a?b=1>.\\\nSecond line\n\n> quoted\n>\n> > deeper\n\nBye')
check('flowed text', md('flowed'), 'This is one long paragraph.\n\n> quoted that goes on\n\n\\--\\\nSig')
check('file name in pieces', md('name2231'), 'hi\n\nAttachments: März report.pdf')
check('boundaries that look alike', md('boundary'), 'rich\n\nsecond \\--b not a boundary')
check('forwarded mail', ['inner text' in md('forward'), '**Inner**' in md('forward')], [True, True])
layout = md('layout')
check('layout tables go', [x for x in layout.split('\n') if x.strip()][:3], ['# News', 'One', 'Side'])
check('data tables stay', [plain('layout')[1].count(x) for x in ('Item', 'Tea', 'A ', 'B ')] + [layout.count('---') > 3], [1, 1, 1, 1, True])
check('styles are dropped, sizes stay', names(md('styled')), names('[link](https://example.org/) ![x](p.png){width="50"}'))

for name, text in {'iso-8859-1': 'Café £5', 'windows-1252': '“quoted” – €9', 'windows-1251': 'Привет, мир', 'koi8-r': 'Привет, мир',
                   'iso-2022-jp': 'こんにちは', 'shift_jis': 'こんにちは', 'iso-8859-2': 'Łódź', 'unknown': 'Café'}.items():
    check('character set ' + name, plain('cs-' + name)[1].strip(), text)
check('no character set', plain('nocharset')[1].strip(), 'Café')
for name, text in {'gb2312': '你好世界', 'big5': '你好', 'euc-kr': '안녕하세요'}.items():
    r = plain('cs-' + name)
    check(name + ': right or a warning', r[1].strip() == text or 'character set' in r[2], True)
check('one broken letter does not spoil the rest', plain('damaged')[1].strip(), 'Привет \ufffd мир, это длинный текст')

r = plain('missing')
check('missing picture', [r[0], r[1].strip(), 'left out' in r[2]], [0, 'a my cat b', True])
r = plain('cut')
check('cut off', [r[0], 'Hello Zoë' in r[1], r[2].count('cut off')], [0, True, 1])
for name in ('notmail', 'empty'):
    r = plain(name)
    check(name, [r[0] != 0, 'does not look like an email' in r[2]], [True, True])
check('300 levels deep', plain('deep')[0], 0)

for kind in ('docx', 'epub', 'odt'):
    run('full.eml', '-o', 'o.' + kind)
    check('pictures in ' + kind, sum(x.endswith('.png') and 'humbnail' not in x for x in zipfile.ZipFile('o.' + kind).namelist()), 3)
check('two mails in one document', run('full.eml', 'plain.eml', '-t', 'plain')[1].count('Bye'), 1)

for args in (['-t', 'markdown', '--extract-media=media', '-o', 'h.md'], ['-t', 'docx', '-o', 'h.docx'], ['-t', 'epub', '-o', 'h.epub'],
             ['-t', 'html', '-s', '--embed-resources', '-o', 'h.html'], ['-t', 'latex', '-o', 'h.tex']):
    check('hostile mail to ' + args[1], run('hostile.eml', *args)[0], 0)
check('hostile mail: nothing loaded', hits, [])
subprocess.run([PANDOC, '-f', 'html', '-t', 'plain'], input=b'<iframe src="http://127.0.0.1:18095/control"></iframe>', capture_output=True)
print('control: pandoc itself loaded', hits)
with open('/etc/hostname') as f:
    secret = f.read().strip()
with open('h.html') as a, open('h.md') as b:
    check('hostile mail: no local file read', secret in a.read() + b.read(), False)
check('hostile mail: picture stays in the folder', [os.path.exists('/tmp/evil.png'), OLD or 'evil.png' in os.listdir('media')], [False, True])

for name, size in (('middle', 3000000), ('big', 18000000)):
    if OLD and (name == 'big' or version < 'pandoc 3.8'):
        continue  # needs too much memory there
    start = time.time()
    run(name + '.eml', '-o', name + '.docx')
    took = time.time() - start
    with zipfile.ZipFile(name + '.docx') as z:
        sizes = [x.file_size for x in z.infolist() if 'media/' in x.filename]
    check('%s mail in %.1f s' % (name, took), [sizes, took < 20], [[size], True])

for path in glob.glob(os.path.join(here, '*.mhtml')):
    code, out, err = run(path, '-t', 'markdown', '-s')
    out = names(out)
    check('page saved by Chromium', [code, 'title: Saved --- page' in out, names('![A](a-b.png)') in out, names('![](c.png)') in out, 'sub/x.html' in out], [0, True, True, True, True])

print(n - bad, 'of', n, 'ok,', version)
sys.exit(bad > 0)
