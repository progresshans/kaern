"""t_pulls.py [light|dark] — the pull requests of a repository on GitHub (a stand-in answers, github.py): the sidebar's
section and the list.

The section has a row for each open one, newest first, between All · Mine · Review above and All Pull Requests below, and
those two stay in view when the rows scroll. The list is as wide as the center and the right panel, the last updated first,
with the same All · Mine · Review, Open · Closed and a filter field; the arrow keys walk it. The checked-out branch's own
has a ✓. A click opens one's page (t_pullpage). Nothing open: what the branch has for a new one, and the ones closed last. A
repository that isn't on GitHub has no section."""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
SPOT = 'sidebar Pull Requests'


def spot(d): return d['phase6']['stacks']['frames'][SPOT]
def section(d): return next(s for s in d['phase6']['stacks']['sidebar'] if s['name'] == 'pullRequests')


launch_prepared(mode, prepare=on_github(token='ghp_check'), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')

    # --- A repository without a GitHub remote has no section, and GitHub isn't asked about it.
    d = show_tab('cluster-config')
    d = settle(lambda d: pulls(d)['accounts'])
    assert pulls(d)['source'] == '' and all(s['name'] != 'pullRequests' for s in d['phase6']['stacks']['sidebar']), pulls(d)
    assert hub.asked == [], hub.asked

    # --- The section.
    show_tab('powerlens')
    k('resize', '1577', '978')
    d = settle(lambda d: pulls(d)['stage'] == 'ready' and section(d)['content'] > 0, label='the pull requests')
    p = pulls(d)
    print('section:', p['sidebar'], p['counts'], 'current', p['current'], 'asked', [n for n, _ in hub.asked])
    assert p['source'] == REPOSITORY and p['sidebar'] == [16, 15, 14, 13, 11]
    assert p['counts'] == {'all': 5, 'mine': 1, 'review': 1} and p['closedCounts']['all'] == 3
    assert p['current'] == 13, 'the branch you are on is #13\'s'
    assert [n for n, _ in hub.asked] == ['PullRequests'], 'one request for the whole section: %s' % hub.asked
    snap('pulls-section', mode)

    # Its five rows don't all fit beside the other sections, so they scroll. What is above and below them stays: a click below
    # the rows opens the list.
    assert section(d)['height'] < section(d)['content'] - 40, 'the rows scroll: %s' % section(d)
    x, y, w, h = spot(d)
    assert abs(h - section(d)['height']) < 1.5, (h, section(d))
    k('click', x + 60, y + h + 14)
    d = settle(lambda d: d['active']['phase4']['screen'] == 'pullRequests', label='All Pull Requests opening the list')
    # Mine, in the bar above the rows (its middle).
    k('click', x + w / 2 - 8, y - 6 - 13)
    d = until(lambda d: pulls(d)['filter'] == 'mine', label='Mine chosen in the sidebar')
    assert pulls(d)['sidebar'] == [13] and numbers(d) == [13], 'the sidebar and the list go by the same choice'
    k('pulls', 'filter', 'all')
    d = settle(lambda d: pulls(d)['filter'] == 'all')

    # --- The list: over the right panel's place, the last updated first.
    assert 'panel' not in frames(d), 'the right panel makes way: %s' % frames(d)
    print('list:', [(r['n'], r['standing'], r['review'], r['checks']) for r in pulls(d)['rows']])
    assert numbers(d) == [15, 16, 14, 13, 11]
    assert [r['standing'] for r in pulls(d)['rows']] == ['waiting', 'ready', 'waiting', 'failing', 'failing']
    assert row(d, 15)['review'] == 'waitingOnYou' and row(d, 14)['checks'] == '2 of 4 done' and row(d, 13)['checks'] == '1 failing'
    snap('pulls-list', mode)
    menu_snap('pulls-menu', 'menu', 'pull', '15', '700', '230')

    k('pulls', 'oldest', 'on'); d = until(lambda d: numbers(d) == [11, 13, 14, 16, 15], label='the oldest update first')
    k('pulls', 'oldest', 'off')
    for text, found in (('#15', [15]), ('minji', [14, 11]), ('SPARKLE', [16]), ('reliability', [11]), ('nothing like it', [])):
        k('pulls', 'query', text)
        until(lambda d: pulls(d)['query'] == text and numbers(d) == found, label='the filter %r' % text)
    snap('pulls-nomatch', mode)
    k('pulls', 'query'); k('pulls', 'filter', 'review')
    d = until(lambda d: numbers(d) == [15], label='Review')
    k('pulls', 'filter', 'all')

    # Closed ones are read when they're asked for.
    assert hub.count('PullRequestPage') == 0
    k('pulls', 'closed', 'on')
    d = settle(lambda d: numbers(d) == [12, 10, 9], label='the closed ones')
    assert [r['standing'] for r in pulls(d)['rows']] == ['closed', 'merged', 'merged'] and pulls(d)['closedCounts'] == {'all': 3, 'mine': 0, 'review': 0}
    snap('pulls-closed', mode)
    k('pulls', 'closed', 'off')
    d = settle(lambda d: numbers(d) == [15, 16, 14, 13, 11])

    # --- Keys: ↓ walks the rows, Return opens one; ⌘F is the list's own field, and Esc leaves it, then the list.
    k('press', 'down'); k('press', 'down'); k('press', 'return')
    d = until(lambda d: shown(d) and shown(d)['number'] == 16, label='Return opening the second row')
    k('press', 'escape')
    d = settle(lambda d: d['active']['phase4']['screen'] == 'pullRequests', label='Esc going back to the list')
    k('key', 'f', 'cmd')
    type_text('minji', into='Filter by #')
    d = until(lambda d: numbers(d) == [14, 11], label='what was typed filtering the list')
    k('press', 'escape')
    d = until(lambda d: pulls(d)['query'] == '' and not d['driver']['typing'], label='Esc emptying the filter')
    assert d['active']['phase4']['screen'] == 'pullRequests'
    k('press', 'escape')
    d = settle(lambda d: d['active']['phase4']['screen'] == '', label='Esc going back to the graph')

    # --- Clicks: on a row in the sidebar, and on one in the list.
    fx, fy, fw, fh = target_frame('pull', '16')
    k('click', fx + 80, fy + fh / 2)
    until(lambda d: shown(d) and shown(d)['number'] == 16, label='a click on a sidebar row')
    k('pulls', 'list'); k('sidebar', 'off')
    settle(lambda d: d['active']['phase4']['screen'] == 'pullRequests')
    fx, fy, fw, fh = target_frame('pull', '11')
    assert fw > 1500, 'the list is as wide as the window: %s' % fw
    k('click', fx + 700, fy + fh / 2)
    until(lambda d: shown(d) and shown(d)['number'] == 11, label='a click on a row of the list')
    k('sidebar', 'on')

    # What is picked in the sidebar shows in the graph: the list makes way.
    k('showRemote', 'origin/develop')
    d = settle(lambda d: d['active']['phase4']['screen'] == '' and d['active']['selection'].startswith('commit'), label='a remote branch leaving the list')

    # The sidebar's filter looks through them too.
    k('sidebarFilter', 'sparkle')
    d = until(lambda d: pulls(d)['sidebar'] == [16], label='the sidebar\'s filter')
    k('sidebarFilter', '')

    # --- Narrow windows: the reviewers go first, then the review; the section opens from the rail, and the list closes it.
    k('pulls', 'list')
    for width in (1090, 830, 760):
        k('resize', width, '700')
        settle(lambda d: abs(d['phase5']['layout']['width'] - width) < 1, label='%d wide' % width)
        snap('pulls-%d' % width, mode)
    k('pulls', 'leave'); k('flyout', 'pullRequests')
    until(lambda d: d['phase5']['layout']['flyout'] == 'pullRequests', label='the section over the graph')
    snap('pulls-flyout', mode)
    k('pulls', 'list')
    until(lambda d: d['phase5']['layout']['flyout'] == '', label='the list closing the section')
    k('resize', '1577', '978')

    # --- Nothing open: the commits a new one would have, then the ones closed last. (The branch is published.)
    hub.pulls = [p for p in board() if p['state'] != 'OPEN']
    hub.default = 'develop'
    k('pulls', 'refresh')
    d = settle(lambda d: pulls(d)['counts']['all'] == 0 and pulls(d)['recentlyClosed'] == [12, 10, 9] and pulls(d)['unmerged'], label='nothing open')
    ahead = git('rev-list', '--count', 'origin/develop..HEAD')
    print('nothing open:', pulls(d)['unmerged'], '| git says', ahead)
    assert pulls(d)['unmerged'] == 'feature/restore-automatic-alpha %s develop' % ahead and pulls(d)['current'] == 0
    snap('pulls-empty', mode)
    subprocess.run([GIT, '-c', 'user.name=Kaern Test', '-c', 'user.email=test@kaern.invalid', 'commit', '-q', '--allow-empty', '-m', 'one more'],
                   cwd=PL, env=ENV, check=True)
    d = settle(lambda d: pulls(d)['unmerged'] == 'feature/restore-automatic-alpha %d develop' % (int(ahead) + 1), label='a commit counted')
    # Another branch is checked out while they're counted: what comes out is about none that's there. The default one has nothing to
    # offer, and back on the first it's counted again.
    hold_at('unmerged')
    subprocess.run([GIT, '-c', 'user.name=Kaern Test', '-c', 'user.email=test@kaern.invalid', 'commit', '-q', '--allow-empty', '-m', 'and another'],
                   cwd=PL, env=ENV, check=True)
    until(lambda d: 'unmerged' in d['driver']['holding'], label='being counted')
    git('symbolic-ref', 'HEAD', 'refs/heads/develop')
    until(lambda d: d['active']['branch'] == 'develop' and pulls(d)['unmerged'] == '', label='on develop')
    k('release', 'unmerged'); time.sleep(0.4)
    d = settle(); assert pulls(d)['unmerged'] == '', 'develop offers the commits of another branch: ' + pulls(d)['unmerged']
    git('symbolic-ref', 'HEAD', 'refs/heads/feature/restore-automatic-alpha')
    d = settle(lambda d: pulls(d)['unmerged'] == 'feature/restore-automatic-alpha %d develop' % (int(ahead) + 2), label='back on the first')
    hub.pulls = []
    k('pulls', 'refresh')
    d = settle(lambda d: pulls(d)['closedCounts']['all'] == 0, label='none at all')
    snap('pulls-never', mode)
finally:
    quit_app()
print('PULLS OK')
