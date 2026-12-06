#!/usr/bin/env python3
# encoding: utf-8
#
# PyCheckMate, a Python checker output beautifier for TextMate.
# Copyright (c) Jay Soffian, 2005. <jay at soffian dot org>
# Inspired by Domenico Carbotta's PyMate.
#
# License: Artistic.
#
# Usage: pycheckmate.py «file.py» (run with the Python the script is for).
# - Out of the box, pycheckmate.py only performs a basic syntax check by
#   compiling the Python code.
# - Install one of ruff, flake8, pyflakes, pycodestyle or pylint for more
#   extensive checking; the first one found (in that order) is used. Checkers
#   are looked up next to the Python running this script (e.g. in a virtual
#   environment), then on the PATH.
# - TM_PYCHECKER may be set to one of those names, or to the full path of the
#   checker, to choose a checker. Set it to "builtin" to only check syntax.
# - TM_PYCHECKER_OPTIONS holds extra arguments passed to the checker.

import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import traceback
from html import escape
from urllib.parse import quote

__version__ = "2.0"

CHECKERS = ["ruff", "flake8", "pyflakes", "pycodestyle", "pylint"]

CHECKER_INFO = {
    # name: (display name, url, extra arguments, added to reported columns)
    "ruff":        ("Ruff",        "https://docs.astral.sh/ruff/",      ["check", "--no-cache", "--output-format=concise"], 0),
    "flake8":      ("flake8",      "https://flake8.pycqa.org/",         [], 0),
    "pyflakes":    ("Pyflakes",    "https://github.com/PyCQA/pyflakes", [], 0),
    "pycodestyle": ("pycodestyle", "https://pycodestyle.pycqa.org/",    [], 0),
    "pylint":      ("Pylint",      "https://pylint.readthedocs.io/",    ["--msg-template={path}:{line}:{column}: {msg_id} {msg} ({symbol})", "--score=n"], 1),
}

# path:line[:column]: message
CHECKER_RE = re.compile(r"^(.*?\.pyw?):(\d+):(?:(\d+):)?\s*(.*)$")

TXMT_URL1_FORMAT = "txmt://open?url=file://%s&line=%s"
TXMT_URL2_FORMAT = "txmt://open?url=file://%s&line=%s&column=%s"

HTML_HEADER_FORMAT = """<html>
<head>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<title>PyCheckMate %s</title>
<style type="text/css">
<!--

body {
  background-color: #D8E2F1;
  margin: 0;
}

div#body {
  border-style: dotted;
  border-width: 1px 0;
  border-color: #666;
  margin: 10px 0;
  padding: 10px;
  background-color: #C9D9F0;
}

div#output{
  padding: 0;
  margin: 0;
  font-family: Monaco;
  font-size: 8pt;
}

strong.title { font-size: 11pt; }
span.stderr { color: red; }
p {margin: 0; padding: 2px 0; }

-->
</style>
</head>
<body>
<div id="body">
<p><strong class="title">%s</strong></p><br>
<div id="output">
"""

HTML_FOOTER = """</div>
</div>
</body>
</html>
"""


def txmt_url(path, line, column=None):
    path = quote(os.path.abspath(path))
    if column:
        return TXMT_URL2_FORMAT % (path, line, column)
    return TXMT_URL1_FORMAT % (path, line)


def print_stderr_line(line):
    # Replace leading whitespace with &nbsp; so that the browser may wrap
    # long lines without losing the indentation.
    stripped = line.lstrip()
    pad = "&nbsp;" * (len(line) - len(stripped))
    print('<span class="stderr">%s%s</span><br>' % (pad, escape(stripped.rstrip())))


def check_syntax(script_path):
    with open(script_path, "rb") as f:
        source = f.read() + b"\n"
    print("Syntax Errors...<br><br>")
    try:
        compile(source, script_path, "exec")
        print("None<br>")
    except SyntaxError as e:
        print('<a href="%s">%s:%s</a> %s' % (txmt_url(script_path, e.lineno, e.offset),
                                             escape(os.path.basename(script_path)),
                                             e.lineno, escape(str(e.msg))))
    except Exception:
        for line in traceback.format_exception(*sys.exc_info()):
            for l in line.splitlines():
                print_stderr_line(l)


def locate(checker):
    """Full path of `checker` (a name or a path), or None."""
    if os.path.dirname(checker):
        return checker if os.access(checker, os.X_OK) else None
    # Next to the running Python (e.g. a virtual environment), maybe symlinked.
    for bindir in (os.path.dirname(sys.executable), os.path.join(sys.prefix, "bin")):
        path = os.path.join(bindir, checker)
        if os.path.isfile(path) and os.access(path, os.X_OK):
            return path
    return shutil.which(checker)


def checker_version(path):
    try:
        res = subprocess.run([path, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                             stderr=subprocess.DEVNULL, universal_newlines=True, timeout=30)
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0:
        return None
    lines = res.stdout.strip().splitlines()
    return lines[0].strip() if lines else ""


def find_checker_program():
    """Returns (path, arguments, description, column offset); path is None
       for the built-in check."""
    tm_pychecker = os.getenv("TM_PYCHECKER")
    opts = shlex.split(os.getenv("TM_PYCHECKER_OPTIONS", ""))

    if tm_pychecker == "builtin":
        return (None, None, "Syntax check only", 0)

    checkers = list(CHECKERS)
    if tm_pychecker:
        checkers.insert(0, tm_pychecker)

    for checker in checkers:
        path = locate(checker)
        if not path:
            continue
        name = os.path.basename(path)
        version = checker_version(path)
        if version is None:
            continue
        display, _, args, column_offset = CHECKER_INFO.get(name, (name, None, [], 0))
        # “ruff 0.6.9”, “pylint 3.3.1”, “7.1.1 (mccabe: …) CPython …”, “3.2.0 Python …”
        version = re.sub(r"^%s\s*" % re.escape(name), "", version, flags=re.I)
        version = re.split(r"[\s,]", version, 1)[0] if version else ""
        return (path, args + opts, ("%s %s" % (display, version)).strip(), column_offset)

    return (None, None, "Syntax check only", 0)


def format_line(line, basepath, column_offset=0):
    match = CHECKER_RE.search(line)
    if not match:
        return escape(line)
    filename, lineno, column, msg = match.groups()
    if column:
        column = int(column) + column_offset
    href = txmt_url(filename, lineno, column)
    path = os.path.abspath(filename)
    if basepath and path.startswith(basepath.rstrip("/") + "/"):
        filename = path[len(basepath.rstrip("/")) + 1:]
    else:
        filename = os.path.basename(filename)
    # naive linewrapping, but it seems to work well enough
    sep = "<br>&nbsp;&nbsp;" if len(filename) + len(msg) > 80 else " "
    return '<a href="%s">%s:%s</a>%s%s' % (href, escape(filename), lineno, sep, escape(msg))


def run_checker_program(checker_bin, checker_opts, script_path, column_offset=0):
    basepath = os.getenv("TM_PROJECT_DIRECTORY")
    cmd = [checker_bin] + list(checker_opts or []) + [script_path]
    with tempfile.TemporaryFile() as err:
        try:
            p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=err)
        except OSError as e:
            print_stderr_line("%s: %s" % (checker_bin, e))
            return
        for raw in p.stdout:
            print("%s<br>" % format_line(raw.decode("utf-8", "replace").rstrip(), basepath, column_offset))
            sys.stdout.flush()
        status = p.wait()
        err.seek(0)
        for line in err.read().decode("utf-8", "replace").splitlines():
            print_stderr_line(line)
    print("<br>Exit status: %s" % status)


def main(script_path):
    checker_bin, checker_opts, checker_ver, column_offset = find_checker_program()
    version_string = "PyCheckMate %s &ndash; %s" % (__version__, escape(checker_ver))
    warning_string = ""
    if not checker_bin and os.getenv("TM_PYCHECKER") != "builtin":
        links = ["<a href=\"javascript:TextMate.system('open %s', null)\">%s</a>" % (CHECKER_INFO[c][1], CHECKER_INFO[c][0]) for c in CHECKERS]
        warning_string = "<p>Please install %s or %s for more extensive code checking.</p><br>" % (", ".join(links[:-1]), links[-1])

    basepath = os.getenv("TM_PROJECT_DIRECTORY")
    if basepath:
        title = "%s &mdash; %s" % (escape(os.path.basename(script_path)), escape(os.path.basename(basepath)))
    else:
        title = escape(script_path)

    print(HTML_HEADER_FORMAT % (title, version_string))
    if warning_string:
        print(warning_string)
    sys.stdout.flush()
    if checker_bin:
        run_checker_program(checker_bin, checker_opts, script_path, column_offset)
    else:
        check_syntax(script_path)
    print(HTML_FOOTER)
    return 0


if __name__ == "__main__":
    if len(sys.argv) == 2:
        sys.exit(main(sys.argv[1]))
    else:
        print("Usage: %s <file.py>" % sys.argv[0], file=sys.stderr)
        sys.exit(1)
