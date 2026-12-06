
# python bindings for soryu's web-preview
from os import path, environ
from shlex import quote
from tm_helpers import sh

webpreview = quote(path.join(environ["TM_SUPPORT_PATH"], "lib/webpreview.sh"))

def html_header(title, subtitle):
    return sh('. %s; html_header %s %s' % (webpreview, quote(title), quote(subtitle)))

def html_footer():
    return sh('. %s; html_footer' % webpreview)
