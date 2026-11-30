"""t_syntax.py [light|dark] — Review colors the code by its language (Settings › Diff › Color the code): a Swift file's
keywords, strings and types, a workflow's YAML keys, in Split and Unified; with the setting off, no colors. The dump's
phase5 `syntax` says what Review shows: its language and each line's colored pieces."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
SWIFT = 'Sources/PowerLens/Release/AlphaVersion.swift'
YAML = '.github/workflows/ci.yml'


def syntax(d): return d['phase5'].get('syntax') or {}
def pieces(d): return ' | '.join(line for line in syntax(d).get('lines', []) if line)


def show(path, language):
    k('review', 'one', path)
    return settle(lambda d: (d['active']['review'] or {}).get('path') == path and syntax(d).get('language') == language
                  and pieces(d) != '', label='%s in Review, colored' % path)


launch_prepared(mode)
show_tab('powerlens')
settle(label='powerlens')
k('select', 'wip')
k('diff', 'split')

d = show(SWIFT, 'Swift')
colored = pieces(d)
print('Swift:', colored[:300])
assert 'keyword:' in colored and 'type:' in colored, colored
snap('syntax-swift-split', mode)
k('diff', 'unified')
settle(label='unified')
snap('syntax-swift-unified', mode)
k('diff', 'split')

d = show(YAML, 'YAML')
colored = pieces(d)
print('YAML:', colored[:300])
assert 'property:' in colored, colored
snap('syntax-yaml', mode)

# Off: the same file, no colors.
k('setting', 'KaernDiffSyntax', 'NO')
d = settle(lambda d: syntax(d).get('language') == 'YAML' and pieces(d) == '', label='no colors with the setting off')
k('setting', 'KaernDiffSyntax', '-')
settle(lambda d: pieces(d) != '', label='colors again')
quit_app()
print('SYNTAX OK')
