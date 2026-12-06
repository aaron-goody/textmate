# coding: utf-8
"""
sitecustomize.py for PyMate (the Python bundle’s Run Script command).

Run Script puts this directory first on PYTHONPATH, so Python imports this
file at startup. It replaces sys.excepthook to intercept any unhandled
exception, format it as HTML and write it to the file descriptor given by
$TM_ERROR_FD, which TextMate shows in the output window. A sitecustomize
module of the user’s own (one that this file shadows) is run first.

Runs inside the user’s Python: Python 3 only, standard library only.
"""

import os
import sys
from html import escape
from traceback import extract_tb
from urllib.parse import quote


def _run_user_sitecustomize():
    import importlib.machinery
    import importlib.util
    here = os.path.dirname(os.path.abspath(__file__))
    path = [p for p in sys.path if os.path.abspath(p or os.curdir) != here]
    try:
        spec = importlib.machinery.PathFinder.find_spec("sitecustomize", path)
        if spec and spec.loader:
            spec.loader.exec_module(importlib.util.module_from_spec(spec))
    except Exception:
        import traceback
        traceback.print_exc()


def _link(filename, line_number, column=None):
    url = ""
    if filename and os.path.exists(filename):
        url = "&url=file://%s" % quote(os.path.abspath(filename))
    if column is None:
        return "txmt://open?line=%i%s" % (line_number, url)
    return "txmt://open?line=%i&column=%i%s" % (line_number, column, url)


def _display_name(filename):
    if filename == "<string>": # exception in exec'd string.
        return "exec"
    if filename and os.path.exists(filename):
        return os.path.basename(filename)
    return "untitled"


def tm_excepthook(e_type, e, tb):
    """
    Catch unhandled exceptions, and write the traceback in pretty HTML
    to the file descriptor given by $TM_ERROR_FD.
    """
    try:
        error_fd = int(os.environ["TM_ERROR_FD"])
        io = open(error_fd, "w", encoding="utf-8", closefd=False)
    except (KeyError, ValueError, OSError):
        return sys.__excepthook__(e_type, e, tb)

    io.write("<div id='exception_report' class='framed'>\n")
    if issubclass(e_type, SyntaxError):
        # the traceback of a SyntaxError is not useful
        line_number, offset = e.lineno or 0, e.offset or 0
        text = (e.text or "").rstrip()
        io.write("<p id='exception'><strong>%s:</strong> %s</p>\n" % (e_type.__name__, escape(str(e.msg))))
        io.write("<pre>%s\n%s</pre>\n" % (escape(text), "&nbsp;" * max(offset - 1, 0) + "↑"))
        io.write("<blockquote><table border='0' cellspacing='0' cellpadding='0'>\n")
        io.write("<tr><td><a class='near' href='%s'>" % _link(e.filename, line_number, offset))
        io.write("line %i, column %i" % (line_number, offset))
        io.write("</a></td>\n<td>&nbsp;in <strong>%s</strong></td></tr>\n" % escape(_display_name(e.filename)))
        io.write("</table></blockquote></div>")
        tb = None
    else:
        message = ", ".join(repr(arg) for arg in e.args) if e.args else ""
        io.write("<p id='exception'><strong>%s:</strong> %s</p>\n" % (e_type.__name__, escape(message)))
    if tb: # now we write out the stack trace if we have a traceback
        io.write("<blockquote><table border='0' cellspacing='0' cellpadding='0'>\n")
        for frame in extract_tb(tb):
            filename, line_number, function_name, text = frame[:4]
            io.write("<tr><td><a class='near' href='%s'>" % _link(filename, line_number))
            if function_name and function_name != "?":
                if function_name == "<module>":
                    io.write("<em>module body</em>")
                else:
                    io.write("function %s" % escape(function_name))
            else:
                io.write("<em>at file root</em>")
            io.write("</a> in <strong>%s</strong> at line %i</td></tr>\n" % (escape(_display_name(filename)), line_number))
            io.write("<tr><td><pre class=\"snippet\">%s</pre></tr></td>" % escape(text or ""))
        io.write("</table></blockquote></div>")
    elif not issubclass(e_type, SyntaxError):
        io.write("</div>")
    io.flush()


_run_user_sitecustomize()
sys.excepthook = tm_excepthook
