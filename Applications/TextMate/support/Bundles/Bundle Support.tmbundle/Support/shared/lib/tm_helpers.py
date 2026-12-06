# -*- coding: UTF-8 -*-
"""
tm_helpers.py

A collection of useful helper functions and classes for writing
commands in Python 3 for TextMate.
"""
import plistlib
import re
import shlex
import subprocess
from os import environ as env


def to_plist(obj):
    """ Serialize `obj` as an XML property list (a str). """
    return plistlib.dumps(obj).decode("utf-8")


def from_plist(data):
    """ Parse a property list given as str or bytes (XML or binary). """
    if isinstance(data, str):
        data = data.encode("utf-8")
    return plistlib.loads(data)


# Names from the plistlib that used to be bundled here.
writePlistToString = to_plist
readPlistFromString = from_plist


def current_word(pat, direction="both"):
    """ Return the current word from the environment.

        pat       – A regular expression (as a raw string) matching word characters.
                    Typically something like this:  r"[A-Za-z_]*".
        direction – One of "both", "left", "right".  The function will look in
                    the specified directions for word characters.
    """
    word = ""
    if "TM_SELECTED_TEXT" in env:
        word = env["TM_SELECTED_TEXT"]
    elif "TM_CURRENT_WORD" in env and env["TM_CURRENT_WORD"]:
        line, x = env["TM_CURRENT_LINE"], int(env["TM_LINE_INDEX"])
        # get text before and after the index.
        first_part, last_part = line[:x], line[x:]
        word_chars = re.compile(pat)
        m = word_chars.match(first_part[::-1])
        if m and direction in ("left", "both"):
            word = m.group(0)[::-1]
        m = word_chars.match(last_part)
        if m and direction in ("right", "both"):
            word += m.group(0)
    return word


def env_python():
    """ Return (python, version) from env.

        python is a shell command line. version is an int made of the major
        and minor version digits, e.g. 27 for 2.7 and 312 for 3.12.

        Uses the environment variable TM_PYTHON, then the #! in the
        environment variable TM_FIRST_LINE, then "/usr/bin/env python3".
    """
    candidates = []
    if env.get("TM_PYTHON"):
        candidates.append(shlex.quote(env["TM_PYTHON"]))
    m = re.match(r"^#!\s*(\S.*)$", env.get("TM_FIRST_LINE", ""))
    if m:
        candidates.append(m.group(1).strip())
    candidates.append("/usr/bin/env python3")
    for python in candidates:
        out = sh(python + " -S -c 'import sys; print(\"%d%d\" % sys.version_info[:2])' 2>/dev/null").strip()
        if out.isdigit():
            return python, int(out)
    return candidates[-1], 0


def sh(cmd):
    """ Execute `cmd` with /bin/sh and return its stdout as a string. """
    res = subprocess.run(cmd, shell=True, stdout=subprocess.PIPE, universal_newlines=True)
    return res.stdout


def sh_escape(s):
    """ Escape `s` for the shell. """
    return re.sub(r"(?=[^a-zA-Z0-9_.\/\-\x7F-\U0010FFFF\n])", r'\\', s).replace("\n", "'\n'")
