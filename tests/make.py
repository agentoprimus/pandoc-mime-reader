"""Test messages: python3 make.py FOLDER"""
import sys, zlib, struct, os
from email.message import EmailMessage
from email import policy
d = sys.argv[1]
def png(r, g, b, w=40, h=30):
    raw = b''.join(b'\0' + bytes([r, g, b]) * w for _ in range(h)); c = lambda t, x: struct.pack('>I', len(x)) + t + x + struct.pack('>I', zlib.crc32(t + x))
    return b'\x89PNG\r\n\x1a\n' + c(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + c(b'IDAT', zlib.compress(raw)) + c(b'IEND', b'')
def msg(subject='Grüße aus Łódź — a long subject that has to be folded because it goes on and on, naïve café', **h):
    m = EmailMessage(); m['Subject'] = subject; m['From'] = 'Zoë Müller <zoe@example.org>'; m['To'] = 'Bob <bob@example.org>'; m['Date'] = 'Sat, 26 Dec 2026 10:00:00 +0200'
    for k, v in h.items(): m[k] = v
    return m
def save(name, m, crlf=False): open(os.path.join(d, name), 'wb').write(m.as_bytes(policy=policy.SMTP if crlf else policy.default))
for crlf in (False, True):
    m = msg(); m.set_content('Plain version\n'); m.add_alternative('<html><body><p>Hello <b>Zoë</b> ünï</p><img src="cid:pic1@x" alt="red"><p>after</p><img src="cid:pic2@x"></body></html>', subtype='html')
    m.get_payload()[1].add_related(png(255, 0, 0), 'image', 'png', cid='<pic1@x>', filename='photo.png'); m.get_payload()[1].add_related(png(0, 0, 255), 'image', 'png', cid='<pic2@x>', filename='photo.png')
    m.add_attachment(b'%PDF-1.4 x', maintype='application', subtype='pdf', filename='Rechnung März.pdf'); m.add_attachment(png(0, 255, 0), 'image', 'png', filename='green.png')
    save('full-crlf.eml' if crlf else 'full.eml', m, crlf)
m = msg('Plain'); m.set_content('Hi,\n\nsee https://example.org/a?b=1.\nSecond line\n\n> quoted\n>> deeper\n\nBye\n'); save('plain.eml', m)
m = msg('Hostile'); m.set_content('x'); m.add_alternative('<p>text</p><img src="http://127.0.0.1:18095/track.png" alt="remote"><img src="/etc/hostname" alt="local"><img src="file:///etc/hostname"><iframe src="http://127.0.0.1:18095/frame"></iframe><IFRAME SRC="http://127.0.0.1:18095/frame2"></IFRAME><video src="http://127.0.0.1:18095/v.mp4" poster="http://127.0.0.1:18095/poster.png"></video><audio src="http://127.0.0.1:18095/a.mp3"></audio><embed src="http://127.0.0.1:18095/e"><object data="http://127.0.0.1:18095/o"></object><svg><image href="http://127.0.0.1:18095/svg.png"/></svg><link rel="stylesheet" href="http://127.0.0.1:18095/c.css"><script src="http://127.0.0.1:18095/s.js"></script><picture><source srcset="http://127.0.0.1:18095/ps.png"><img src="http://127.0.0.1:18095/p.png"></picture><input type="image" src="http://127.0.0.1:18095/i.png"><img srcset="http://127.0.0.1:18095/ss.png 1x"><img src="cid:evil@x">', subtype='html')
m.get_payload()[1].add_related(png(9, 9, 9), 'image', 'png', cid='<evil@x>', filename='../../../../tmp/evil.png'); save('hostile.eml', m)
H = 'From: a@example.org\nSubject: %s\nDate: 1 Jan 99 10:00:00 GMT\n'
def raw(name, text): open(os.path.join(d, name), 'wb').write(text if isinstance(text, bytes) else text.encode())
for cs, t in (('iso-8859-1', 'Café £5'), ('windows-1252', '“quoted” – €9'), ('windows-1251', 'Привет, мир'), ('koi8-r', 'Привет, мир'), ('iso-2022-jp', 'こんにちは'), ('gb2312', '你好世界'), ('shift_jis', 'こんにちは'), ('euc-kr', '안녕하세요'), ('iso-8859-2', 'Łódź'), ('big5', '你好')):
    raw(f'cs-{cs}.eml', (H % cs + f'Content-Type: text/plain; charset={cs}\nContent-Transfer-Encoding: 8bit\n\n').encode() + t.encode(cs) + b'\n')
raw('cs-unknown.eml', H % 'x' + 'Content-Type: text/plain; charset=x-nonsense\n\nCafé\n'); raw('nocharset.eml', (H % 'x' + '\n').encode() + 'Café'.encode('latin-1'))
raw('cut.eml', open(os.path.join(d, 'full.eml'), 'rb').read()[:1500]); raw('missing.eml', H % 'x' + 'Content-Type: text/html\n\n<p>a <img src="cid:nothere" alt="my cat"> b</p>')
raw('split.eml', H % '=?utf-8?B?R3LDvMM=?=\n =?utf-8?B?n2U=?= and =?iso-8859-1?Q?caf=E9_x?=' + '\nbody\n')
raw('flowed.eml', H % 'x' + 'Content-Type: text/plain; charset=utf-8; format=flowed\n\nThis is one \nlong paragraph.\n\n> quoted that \n> goes on\n-- \nSig\n')
raw('name2231.eml', H % 'x' + 'Content-Type: multipart/mixed; boundary=b\n\n--b\n\nhi\n--b\nContent-Type: application/pdf\nContent-Disposition: attachment; filename*0*=utf-8\'\'M%C3%A4rz%20; filename*1="report.pdf"\n\nx\n--b--\n')
raw('boundary.eml', H % 'x' + 'Content-Type: multipart/mixed; boundary="b"\n\npreamble\n--b\nContent-Type: multipart/alternative; boundary="bb"\n\n--bb\n\nplain\n--bb\nContent-Type: text/html\n\n<p>rich</p>\n--bb--\n\n--b\nContent-Type: text/plain\n\nsecond --b not a boundary\n--b--\nepilogue\n')
raw('forward.eml', H % 'Outer' + 'Content-Type: multipart/mixed; boundary=b\n\n--b\n\nsee below\n--b\nContent-Type: message/rfc822\n\nFrom: c@example.org\nSubject: Inner\n\ninner text\n--b--\n')
raw('layout.eml', H % 'x' + 'Content-Type: text/html\n\n<table><tr><td><table width=600><tr><td><h1>News</h1><p>One</p></td></tr></table></td><td><p>Side</p><p>&nbsp;</p></td></tr></table><table><tr><th>Item</th><th>Price</th></tr><tr><td>Tea</td><td>3</td></tr></table><table><tr><td>A</td><td>1</td></tr><tr><td>B</td><td>2</td></tr></table>')
raw('notmail.eml', 'just some words\nwithout any headers\n'); raw('empty.eml', '')
raw('deep.eml', H % 'x' + ''.join(f'Content-Type: multipart/mixed; boundary=b{i}\n\n--b{i}\n' for i in range(300)) + '\nbottom\n')
m = msg('Big'); m.set_content('big'); m.add_attachment(os.urandom(18_000_000), 'image', 'jpeg', filename='big.jpg'); save('big.eml', m)
raw('damaged.eml', (H % 'x' + 'Content-Type: text/plain; charset=utf-8\n\n').encode() + 'Привет '.encode() + b'\xd0' + ' мир, это длинный текст\n'.encode())
m = msg('Styled'); m.set_content('<p><a href="https://example.org/" style="color:red" target="_blank">link</a> <img src="cid:p@x" alt="x" width="50" border="0" style="display:block"></p>', subtype='html'); m.add_related(png(1, 2, 3), 'image', 'png', cid='<p@x>', filename='p.png'); save('styled.eml', m)
m = msg('Middle'); m.set_content('middle'); m.add_attachment(os.urandom(3_000_000), 'image', 'jpeg', filename='middle.jpg'); save('middle.eml', m)
