#!/usr/bin/env python3
"""html2text: Turn HTML into equivalent Markdown-structured text.

Runs the html2text package vendored in ../vendor/html2text: version
2025.4.15 from https://github.com/Alir3z4/html2text (PyPI: html2text),
GPL-3.0 (see COPYING there), unmodified. Reads HTML from stdin (or the file
given as argument), writes Markdown to stdout. Requires Python 3.9+.
"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "vendor"))

from html2text.cli import main

if __name__ == "__main__":
    main()
