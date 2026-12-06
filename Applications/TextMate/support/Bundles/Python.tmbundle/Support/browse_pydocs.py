#!/usr/bin/env python3
# kumar.mcmillan at gmail
#
# Starts DocMate’s pydoc server for the running Python (unless it is already
# running), opens it in the browser and prints an HTML fragment about it.

import os
import subprocess
import sys
from html import escape

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "DocMate"))
import docmate

STYLE = """
<style type="text/css">
body { color: #fff; }
h2, dt { padding: 1em 0.3em 0.3em 0.3em; }
h2 { background: #7799ee; }
dl { margin: 0; }
dt { text-align: right; width: 5em; background: #ee77aa; float: left; }
dd { background: #ffc8d8; padding-top: 1em; }
dd a { margin-left: 0.5em; }
h2, dd { margin-bottom: 3px; }
dd:after {
    content: ".";
    display: block;
    height: 0;
    clear: both;
    visibility: hidden;
}
</style>
"""


def info(url):
    def dd(term, link):
        return '<dt>%s</dt><dd><a href="%s">%s</a></dd>' % (term, escape(link), escape(link))
    return "%s\n<h2>Pydoc Server</h2>\n<dl>\n%s\n</dl>" % (STYLE, "\n".join([
        dd("url", url),
        dd("log", "file://" + docmate.LOG)]))


def main():
    url = docmate.launch_pydoc_server()
    if not docmate.accessible(url):
        print("<p>The pydoc server did not start, see <a href=\"file://%s\">%s</a>.</p>" % (escape(docmate.LOG), escape(docmate.LOG)))
        return 1
    print(info(url))
    subprocess.call(["open", url])
    return 0


if __name__ == "__main__":
    sys.exit(main())
