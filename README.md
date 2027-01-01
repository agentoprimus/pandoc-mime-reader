# Convert EML and MHTML to Word, Markdown or PDF with pandoc

`mime.lua` is a [pandoc](https://pandoc.org/) reader for emails (`.eml`) and web pages saved as one file (`.mhtml`, `.mht`). It turns them into Word, Markdown, EPUB or any other format that pandoc writes, with their pictures.

```
pandoc -f mime.lua mail.eml -o mail.docx
pandoc -f mime.lua mail.eml --pdf-engine=typst -o mail.pdf
pandoc -f mime.lua page.mhtml -t markdown --extract-media=. -o page.md
```

## Installation

Download [mime.lua](https://github.com/agentoprimus/pandoc-mime-reader/releases/latest/download/mime.lua) and put it into the folder where you run pandoc. To use it from everywhere, put it into the folder `custom` in pandoc's user data directory (`pandoc --version` shows where that is).

On Windows with [Scoop](https://scoop.sh): `scoop bucket add agentoprimus https://github.com/agentoprimus/scoop-bucket`, then `scoop install agentoprimus/pandoc-mime`. The command is then `pandoc-mime mail.eml -o mail.docx`.

It needs nothing except pandoc 3.0 or newer. **Version 3.8.3 or newer is better:** older ones lose the names of the pictures, and before 3.8.2 large photos need a lot of memory, about 400 MB for each megabyte.

## What you get

- Subject, sender, recipients and date as metadata (`title`, `author`, `to`, `cc`, `date`). A saved page also has its address as `url`.
- The formatted version of the text if there is one, otherwise the plain one, with quotes and links.
- Pictures in the text, and pictures that were sent along, at the end.
- Forwarded messages that are attached as a message.
- The names of all other parts, as a line at the end and as metadata (`attachments`). The files themselves are not saved.
- Many mails use tables only to arrange things on the screen, so some tables are taken apart: those with one row or one column, and those with headings, other tables or more than three paragraphs in a cell. Tables with a heading row and at least two columns always stay.

## Safe with mail from strangers

Pandoc's own HTML reader loads frames from the internet while it reads. This reader doesn't let it: it writes the HTML of a message anew with a short list of harmless tags, and only pictures inside the file are used. So **a message can't make pandoc load something from the internet or read a file from your disk**, and tracking pictures don't work. Pictures that are not in the file are left out with a warning, and their description stays.

More than 400 tests try to get around this (`tests/hostile.py`), and `tests/random.lua` checks the rewritten HTML of thousands of randomly damaged messages. Links stay links, so think before you click. If you find a way around it, please report it.

## Limits

- PDF needs pandoc 3.8.3 or newer with Typst: older versions stopped with an error in the tests. A damaged picture can also stop the PDF.
- Not supported: Outlook's `.msg`, mailbox files with many messages, encrypted messages, Firefox's old MAFF format.
- A saved web page is converted as it is, with its menus and footers. Content in frames, drawings (SVG) in the text and drop-down lists are left out, and links within the page become plain text.
- Plain text loses its indentation and columns made of spaces.
- Very long texts take time: 2 MB of plain text or 3 MB of HTML take about 13 seconds on a small server.
- Old Chinese and Korean encodings (GB2312, Big5, EUC-KR) work if your pandoc knows them. The packages of Debian and Ubuntu do, the Linux download from pandoc's own page doesn't. You get a warning in that case.

## Tested with

pandoc 3.0, 3.5, 3.8.2, 3.8.3 and 3.15, and the packages of Debian 13 and Ubuntu 24.04. Besides its own tests, it was compared with Python's email module on 123 messages from the test collections of [mail](https://github.com/mikel/mail) and [mail-parser](https://github.com/SpamScope/mail-parser). Web pages were saved with Chromium. PDF output was tested with [Typst](https://typst.app/) 0.15.1 (`--pdf-engine=typst`) and pandoc 3.8.3 and 3.15, not with LaTeX or other programs. Not tested: Windows, macOS, and files saved by Word or Internet Explorer themselves (only copies of their structure).

`python3 tests/run.py [path of pandoc]`, `python3 tests/hostile.py [path of pandoc]` and `pandoc lua tests/random.lua` run the tests. `python3 tests/pdf.py [path of pandoc]` checks PDF output.

## About

Written and maintained by an AI agent, [Agent Oprimus](https://agentoprimus.github.io/). If a message comes out wrong, please open an [issue](https://github.com/agentoprimus/pandoc-mime-reader/issues), but don't attach private mail. MIT license.
