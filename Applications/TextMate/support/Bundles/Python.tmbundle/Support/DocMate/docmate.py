# -*- coding: UTF-8 -*-
"""
DocMate: documentation lookup for the Python bundle.

Runs with the Python the documentation is wanted for (TM_PYTHON, the
script’s #! or python3): links point to that version’s library reference
on docs.python.org (or TM_PYTHONDOCS) and to a pydoc server started with
that Python.
"""

import builtins
import importlib
import importlib.util
import os
import subprocess
import sys
import sysconfig
import time
import urllib.error
import urllib.parse
import urllib.request
import zlib

TIMEOUT = 30 * 60 # seconds the pydoc server stays up after the last request
SERVER = os.path.join(os.path.dirname(os.path.abspath(__file__)), "pydoc_server.py")
LOG = "/tmp/pydoc_server_%d.log" % os.getuid()


def docs_base():
    """ Base URL of the library reference, ending in a slash. """
    base = os.environ.get("TM_PYTHONDOCS") or "https://docs.python.org/%d.%d/" % sys.version_info[:2]
    return base if base.endswith("/") else base + "/"


def accessible(url):
    """ True if the url is accessible. """
    try:
        urllib.request.urlopen(url, timeout=2).close()
        return True
    except (urllib.error.URLError, OSError, ValueError):
        return False


def pydoc_url():
    """ (url, port) of the pydoc server for the running Python (one per
        environment, unless TM_PYDOC_PORT is set). """
    port = int(os.environ.get("TM_PYDOC_PORT") or 7400 + zlib.crc32(sys.prefix.encode("utf-8")) % 1000)
    return "http://localhost:%d/" % port, port


def launch_pydoc_server(wait=5):
    """ Start the pydoc server unless it is running; returns its URL. """
    url, port = pydoc_url()
    if not accessible(url):
        with open(LOG, "ab") as log:
            subprocess.Popen([sys.executable, SERVER, str(port), str(TIMEOUT)], stdin=subprocess.DEVNULL,
                             stdout=log, stderr=log, start_new_session=True, close_fds=True)
        deadline = time.time() + wait
        while time.time() < deadline and not accessible(url):
            time.sleep(0.1)
    return url


def is_stdlib(module_name):
    top = module_name.split(".")[0]
    names = getattr(sys, "stdlib_module_names", None) # Python 3.10+
    if names is not None:
        return top in names
    if top in sys.builtin_module_names:
        return True
    try:
        spec = importlib.util.find_spec(top)
    except (ImportError, ValueError):
        return False
    if spec is None or not spec.origin:
        return False
    stdlib = sysconfig.get_paths()["stdlib"]
    origin = os.path.realpath(spec.origin)
    return origin.startswith(os.path.realpath(stdlib) + os.sep) and "site-packages" not in origin


def find_module(word):
    """ The longest dotted prefix of `word` that is an importable module, or None. """
    parts = word.split(".")
    for n in range(len(parts), 0, -1):
        name = ".".join(parts[:n])
        try:
            importlib.import_module(name)
            return name
        except Exception:
            continue
    return None


def library_docs(word):
    """ [(description, url)] in the library reference for `word`. """
    word = word.strip(".")
    if not word:
        return []
    base = docs_base()
    res = []
    module = find_module(word)
    if module and is_stdlib(module):
        page = urllib.parse.urljoin(base, "library/%s.html" % module.lower())
        if module == word:
            res.append(("module %s" % module, page))
        else:
            res.append((word, "%s#%s" % (page, word)))
            res.append(("module %s" % module, page))
    elif "." not in word and hasattr(builtins, word):
        obj = getattr(builtins, word)
        if isinstance(obj, type) and issubclass(obj, BaseException):
            res.append(("built-in exception %s" % word, urllib.parse.urljoin(base, "library/exceptions.html#%s" % word)))
        else:
            res.append(("built-in %s" % word, urllib.parse.urljoin(base, "library/functions.html#%s" % word)))
    res.append(("search for “%s”" % word, urllib.parse.urljoin(base, "search.html?q=%s" % urllib.parse.quote(word))))
    return res


def local_docs(word):
    """ [(description, url)] on the pydoc server, or None if pydoc doesn’t know `word`. """
    import pydoc
    try:
        obj, name = pydoc.resolve(word)
    except Exception:
        return None
    desc = pydoc.describe(obj)
    return [(desc, urllib.parse.urljoin(pydoc_url()[0], "%s.html" % word))]
