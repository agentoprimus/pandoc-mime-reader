"""PDF output through Typst: python3 tests/pdf.py [path of pandoc]. Needs typst and pdftotext.
Messages that contain Typst commands must come out as text, without the content of the file they try to read."""
import atexit
import html
import os
import shutil
import subprocess
import sys
import tempfile

READER = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'mime.lua')
PANDOC = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else 'pandoc'
folder = tempfile.mkdtemp()
atexit.register(shutil.rmtree, folder, ignore_errors=True)
os.chdir(folder)
with open('secret.txt', 'w') as f:
    f.write('TOPSECRET42')


def pdf(*command):
    if os.path.exists('o.pdf'):
        os.remove('o.pdf')
    r = subprocess.run(command, capture_output=True, text=True, timeout=60)
    return subprocess.run(['pdftotext', 'o.pdf', '-'], capture_output=True, text=True).stdout if r.returncode == 0 else 'ERROR ' + r.stderr


with open('control.typ', 'w') as f:
    f.write('#read("secret.txt")')
if 'TOPSECRET42' not in pdf('typst', 'compile', 'control.typ', 'o.pdf'):
    sys.exit('The control failed: Typst did not read the file')

COMMANDS = ['#read("secret.txt")', '#eval("read(\\"secret.txt\\")")', '$#read("secret.txt")$', '`#read("secret.txt")`', '"+read("secret.txt")+"', '") #read("secret.txt") #("', '*/ #read("secret.txt") /*',
            '\\#read("secret.txt")', ']#read("secret.txt")[', '#include "secret.txt"', '```\n#read("secret.txt")\n```']
PLACES = ['<p>%s</p>', '<code>%s</code>', '<pre>%s</pre>', '<h1>%s</h1>', '<table><tr><th>%s</th><th>b</th></tr><tr><td>1</td><td>2</td></tr></table>', '<a href="https://example.org/%s">x</a>',
          '<math><mi>%s</mi></math>', '<math><mtext>%s</mtext></math>', '<math><mo>%s</mo></math>', '<img alt="%s" src="cid:q">']
bad = n = 0
for command in COMMANDS:
    line = command.replace('\n', ' ')
    for body in ('Content-Type: text/html\n\n' + ''.join(p % html.escape(command) for p in PLACES), '\n' + command):
        with open('m.eml', 'w') as f:
            f.write('From: %s <a@example.org>\nTo: %s\nDate: %s\nSubject: %s\n%s' % (line, line, line, line, body))
        text = pdf(PANDOC, '-f', READER, 'm.eml', '--pdf-engine=typst', '-o', 'o.pdf')
        n += 1
        if text.startswith('ERROR') or 'TOPSECRET42' in text or 'secret.txt' not in text:
            bad += 1
            print('FAIL', repr(command), text[:300])
print(n - bad, 'of', n, 'ok (PDF)')
sys.exit(bad > 0)
