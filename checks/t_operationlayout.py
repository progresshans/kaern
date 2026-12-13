"""The toolbar and status bar stay put when a merge stops, Search opens, or the window
gets shorter. Long lists on either side shrink with the window. At minimum height the
columns can scroll past their headers to reach the last section and the commit button."""
import os, sys
from pathlib import Path
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
from scen6 import run

mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
WIDTH, TALL, SHORT = 1440, 900, 520
OPERATION, FIND, STATUS = 42, 46, 26
FILE, FOLDER, FILTER = 26, 24, 44


def prepare():
    """Fill Local before the merge and both file lists afterwards. The sample already has two conflicts."""
    head = run(PL, 'rev-parse', 'HEAD')
    run(PL, 'update-ref', '--stdin', stdin=''.join(
        'create refs/heads/feature/layout-%02d %s\n' % (i, head) for i in range(30)))
    topic = run(PL, 'branch', '--show-current')
    folder = Path(PL) / 'reports'
    for branch, count in [('develop', 100), (topic, 52)]:
        run(PL, 'switch', branch)
        folder.mkdir(exist_ok=True)
        for i in range(count):
            (folder / ('report-%03d.txt' % i)).write_text(branch + '\n')
        run(PL, 'add', 'reports')
        run(PL, 'commit', '-qm', 'Write reports on ' + branch)


def panes(d): return d['phase5']['layout']['panes']['frames']
def frame(d, name): return d['phase6']['stacks']['frames'][name]
def bottom(f): return f[1] + f[3]


def check_panes(height, bars):
    def fits(d):
        top = d['phase5']['layout']['chromeHeight'] + bars
        for name in ('sidebar', 'panel'):
            f = panes(d)[name]
            if abs(f[1] - top) >= 1 or abs(bottom(f) - (height - STATUS)) >= 1: return False
        return True
    d = until(fits, label='panes between the upper bars and status bar at height %d with %d pt of bars' % (height, bars))
    print('window', height, 'bars', bars, 'panes', panes(d))
    return d


def visible_files(d, minimum):
    panel = panes(d)['panel']
    for name in ('changes unstaged', 'changes staged'):
        f = frame(d, name)
        if f[3] < minimum or f[1] < panel[1] or bottom(f) > bottom(panel):
            return False
    return True


def open_first_file(which):
    d = full_dump()
    path = d['active'][which][0]
    x, y, w, _ = frame(d, 'changes ' + which)
    k('click', x + w / 2, y + FILE / 2)
    until(lambda d: not d['driver']['pointerBusy'] and d['active']['review']['path'] == path,
          label='the first %s row opens %s' % (which, path))
    k('review', 'off')
    until(lambda d: d['active']['review'] is None, label='back to the graph')


def worktrees_visible(d):
    f = frame(d, 'sidebar Worktrees')
    sidebar = panes(d)['sidebar']
    return f[3] >= 42 and sidebar[1] <= f[1] and bottom(f) <= bottom(sidebar) - FILTER


launch_prepared(mode, 'conflict', prepare=prepare, drop=['-KaernFileTree'])
try:
    show_tab('powerlens')
    check_panes(TALL, 0)
    k('merge', 'develop')
    settle(lambda d: d['active']['operation'] == 'merge' and d['phase6']['screen'] == 'conflicts'
           and len(d['active']['phase4']['conflicted']) == 54, label='merge stopped in the conflict editor')
    check_panes(TALL, OPERATION)
    k('closeScreen')
    k('select', 'wip')
    settle(lambda d: not d['phase6']['screen'] and d['active']['selection'] == 'wip'
           and visible_files(d, FILE), label='both file lists under the merge bar')
    d = check_panes(TALL, OPERATION)
    snap('operation-lists', mode)

    # Crossing the threshold for scrolling the whole column keeps the same text editor.
    x, y, _, _ = frame(d, 'changes composer')
    k('summary', 'draft')
    k('click', x + 80, y + 46)
    until(lambda d: not d['driver']['pointerBusy'] and field_ready(d, holding='draft'), label='editing the summary')
    for height in (SHORT, TALL):
        k('resize', WIDTH, height)
        d = check_panes(height, OPERATION)
        assert field_ready(d, holding='draft'), 'resizing ended editing of the summary'

    k('search')
    check_panes(TALL, OPERATION + FIND)
    k('resize', WIDTH, SHORT)
    check_panes(SHORT, OPERATION + FIND)
    d = until(lambda d: visible_files(d, FILE) and bottom(frame(d, 'changes composer')) > bottom(panes(d)['panel']),
              label='a file in each list remains visible in the short window')
    snap('operation-short', mode)
    open_first_file('unstaged')
    open_first_file('staged')

    # Scroll from the panel header, outside the individual lists.
    x, y, _, _ = panes(d)['panel']
    k('scrollRun', x + 80, y + 10, -18, 12, 120)
    until(lambda d: bottom(frame(d, 'changes composer')) <= bottom(panes(d)['panel']) + 1,
          label='the whole composer including its commit button')
    k('scrollRun', x + 80, y + 10, 18, 12, 120)
    until(lambda d: frame(d, 'changes header')[1] >= y - 1, label='back at the top of the panel')
    k('fileList', 'tree')
    d = until(lambda d: visible_files(d, FOLDER + FILE), label='a folder and a file in each tree')

    # Scroll the sidebar to Worktrees. The first branch is now behind the bars and
    # must no longer own a right-click there, even though its own list hasn't moved.
    first = frame(d, 'sidebar Local')
    k('scrollRun', 60, y + 12, -28, 14, 120)
    d = until(lambda d: worktrees_visible(d) and bottom(frame(d, 'sidebar Local')) < y,
              label='last section visible, Local scrolled out')
    local = frame(d, 'sidebar Local')
    assert local[1] > d['phase5']['layout']['chromeHeight']
    k('rightClick', 85, local[1] + local[3] / 2, 'snap', os.path.join(RUN_DIR, 'hidden-row.png'))
    steady()
    assert not full_dump()['phase5']['windows'][0]['lastTarget'], 'hidden branch took the right-click'

    # The same row owns its menu again once the outer scroll view brings it into view.
    k('scrollRun', 60, y + 12, 28, 14, 120)
    until(lambda d: frame(d, 'sidebar Local') == first, label='Local back in view')
    menu_snap('operation-local', 'rightClick', 85, first[1] + first[3] / 2)
    assert full_dump()['phase5']['windows'][0]['lastTarget'].startswith('branch(')

    # In the narrowest window a section opened from the rail should already be in view.
    k('resize', 760, SHORT)
    until(lambda d: 'sidebar' not in panes(d), label='sidebar folded to the rail')
    k('flyout', 'worktrees')
    until(worktrees_visible, label='Worktrees revealed in the short flyout')
    k('flyout', 'off')
    k('resize', WIDTH, TALL)
    check_panes(TALL, OPERATION + FIND)
    k('search', 'off')
    check_panes(TALL, OPERATION)
    k('abortOp')
    settle(lambda d: not d['active']['operation'], label='the sample merge aborted')
    check_panes(TALL, 0)
    print('OPERATION LAYOUT OK')
finally:
    quit_app()
