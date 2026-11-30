"""t_linepick.py [light|dark] — clicks in Review's diff do what they say: a click on a changed line picks it (in
Split each side on its own), ⌘-click adds a line, ⇧-click picks the range, a click on an unchanged line picks
nothing; the same in Unified; and a click on a hunk's Unstage Hunk unstages it, while letting go of the button away
from it does nothing. The clicks go through the window, as the pointer's do (the other checks pick lines with the
driver's `pickLines`, which asks the model)."""
import os, sys, time
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
SWIFT = 'Sources/PowerLens/Release/AlphaVersion.swift'
LEFT, RIGHT, MIDDLE = 430, 900, 640


def picks(d): return d['active']['linePicks']['lines']


def click(x, y, *keys):
    k('click', x, y, 1, *keys)
    time.sleep(0.15)
    return picks(settle(label='after a click at %d, %d' % (x, y)))


def rows(x):
    """The rows a plain click picks a line in, from the top: (y, the line)."""
    found = []
    # A row is 20 pt tall.
    for y in range(186, 470, 20):
        k('clearLines')
        now = click(x, y)
        assert len(now) <= 1, now
        if now and (not found or found[-1][1] != now[0]): found.append((y, now[0]))
    return found


launch_prepared(mode)
show_tab('powerlens')
settle(label='powerlens')
k('select', 'wip')
k('diff', 'split')
k('review', 'one', SWIFT)
settle(lambda d: (d['active']['review'] or {}).get('path') == SWIFT, label='the file in Review')

# Split: the old side picks deleted lines, the new side added ones, each its own.
old = rows(LEFT)
new = rows(RIGHT)
print('old side:', old)
print('new side:', new)
assert len(old) >= 4 and len(new) >= 4, 'changed lines pick on both sides'
assert not {line for _, line in old} & {line for _, line in new}, 'a side picks its own line'
(y0, deleted), (y1, _) = old[0], old[-1]
added = dict(new).get(y0) or next(line for y, line in new if abs(y - y0) < 10)
k('clearLines')
assert click(LEFT, y0) == [deleted]
assert click(RIGHT, y0) == [added], 'a plain click picks only its line'
assert sorted(click(LEFT, y0, 'cmd')) == sorted([deleted, added]), '⌘-click adds a line'
ranged = click(LEFT, y1, 'shift')
assert len(ranged) > 2 and deleted in ranged, '⇧-click picks the range: %s' % ranged
snap('linepick-split', mode)
# An unchanged line (above the first changed one) picks nothing and leaves the picks.
assert sorted(click(LEFT, y0 - 20)) == sorted(ranged), 'an unchanged line picks nothing'

# Unified: a row is one line.
k('clearLines')
k('diff', 'unified')
settle(lambda d: not picks(d), label='unified')
one = rows(MIDDLE)
print('unified:', one)
assert len(one) >= 8, 'each changed line of Unified picks'
assert {deleted, added} <= {line for _, line in one}, 'the lines Split picked are lines of Unified too'
click(MIDDLE, one[0][0])
click(MIDDLE, one[2][0], 'cmd')
assert len(picks(settle(label='two picked'))) == 2
snap('linepick-unified', mode)
k('clearLines')
k('diff', 'split')
settle(lambda d: not picks(d), label='split again')

# The hunk's button: held down and let go away from it, nothing; clicked, the hunk is unstaged. The button ends 12 pt
# before the diff's right edge, and where that edge is depends on the scroll bar: with a mouse attached (and on the CI
# runners) it always shows and takes 17 pt. So the button is looked for from the right, starting clear of the bar.
d = settle(label='before the button')
assert SWIFT in d['active']['staged']
edge = int(d['phase5']['layout']['panes']['frames']['panel'][0])
found = None
for x in range(edge - 22, edge - 70, -8):
    k('mouseDown', x, 174); sync()
    k('mouseUp', 800, 520); sync()
    assert SWIFT in settle(label='let go away from %d' % x)['active']['staged'], 'letting go away from the button does nothing'
    k('click', x, 174)
    time.sleep(0.3)
    if SWIFT not in settle(label='after a click at %d' % x)['active']['staged']:
        found = x
        break
assert found, 'a click on Unstage Hunk unstages the hunk'
print('Unstage Hunk at x = %d (the diff ends at %d)' % (found, edge))
quit_app()
print('LINE PICK OK')
