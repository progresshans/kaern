"""t_pullchanges.py [light|dark] — the changes of a pull request, made by git here (github.py answers for GitHub, and a stand-in
for ssh leads to the sample's remote).

They come when they're asked for: the commits are fetched once, by their ids, and nothing that shows is written. The diff goes
from where the branch left its base, as GitHub's does. Every conversation is under its line, or at the top of its file when the
line is gone. The panel's list, ‹ › and the arrow keys go from file to file, and scrolling moves the list along. One commit can
be looked at by itself. New commits come in with the next read. From nine files on they're under their folders, with a filter.
Lines that GitHub's diff doesn't have take no comments.
Without a connection it says why there are none."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
made = {}


def refs(): return git('for-each-ref', '--format=%(refname) %(objectname)')
def ready(d): return shown(d)['changes'] == 'ready' and not shown(d)['reading']


def many():
    """#11: 24 files in four folders, one of them a picture, on a branch of its own."""
    branch = Branch()
    base = branch.at()
    files = {'Sources/PowerLens/Settings/Pane%02d.swift' % i: 'struct Pane%02d {\n    let id = %d\n}\n' % (i, i) for i in range(12)}
    files.update({'Sources/PowerLens/Release/Step%d.swift' % i: 'enum Step%d {}\n' % i for i in range(5)})
    files.update({'Tests/PowerLensTests/Settings%dTests.swift' % i: 'import Testing\n' for i in range(5)})
    files['NOTES.md'] = '# Notes\n' + ''.join('line %d\n' % i for i in range(400))
    files['Packaging/icon.png'] = bytes.fromhex('89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360f8cfc000000301010018dd8db00000000049454e44ae426082')
    head = branch.commit('feat: reorganize settings navigation', files, 'minji-park', 2000)
    branch.push('refs/pull/11/head')
    hub.pages[11] = page(head=head, base=base, files=changed(branch.root, base, head), timeline=[commit(head, 'feat: reorganize settings navigation', 'minji-park', 2000)])


launch_prepared(mode, prepare=on_ssh(then=lambda: (made.update(board_page(hub)), many())), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='the list')
    before = refs()
    open_page(15)

    # --- They come with the first look at them: one fetch, of commits only.
    k('pulls', 'side', 'changes')
    d = settle(ready, label='the changes')
    p = shown(d)
    print('changed:', p['changed'])
    assert [c.split(' +')[0] for c in p['changed']] == ['M ' + TRACKER, 'M ' + MARKER, 'A ' + RECOVERY], p['changed']
    assert fetches() == ["git-upload-pack 'progresshans/powerlens.git'"], fetches()
    assert refs() == before, 'no ref was written'
    assert not os.path.exists(os.path.join(PL, '.git', 'FETCH_HEAD')) or made['head'] not in open(os.path.join(PL, '.git', 'FETCH_HEAD')).read()
    # The base branch went on since (docs/POWER.md): that isn't part of it.
    assert all('POWER.md' not in c for c in p['changed'])

    # --- The conversations: two under their lines, the outdated one at the top of its file.
    a, b, c = p['threads']
    assert p['places'][TRACKER] == {'file': [], 'outdated': [], 'lines': ['RIGHT%d %s' % (made['tracker'], a), 'RIGHT%d %s' % (made['constant'], b)]}, p['places']
    assert p['places'][MARKER] == {'file': [], 'outdated': [c], 'lines': []}, p['places']
    snap('pullchanges', mode)
    set_setting('KaernDiffLayout', 'unified'); time.sleep(0.4); snap('pullchanges-unified', mode); set_setting('KaernDiffLayout', 'split')

    # From a conversation to its line, and to an outdated one, which opens.
    k('pulls', 'side', 'conversation'); k('pulls', 'thread', c)
    d = until(lambda d: shown(d)['side'] == 'changes' and shown(d)['file'] == MARKER, label='the outdated conversation in the changes')
    snap('pullchanges-outdated', mode)

    # --- From file to file: the list's rows, ‹ ›, and the arrow keys once a row was clicked.
    fx, fy, fw, fh = target_frame('pullFile', RECOVERY)
    k('click', fx + 60, fy + fh / 2)
    until(lambda d: shown(d)['file'] == RECOVERY, label='a click on a file')
    k('press', 'up'); until(lambda d: shown(d)['file'] == MARKER, label='↑ going to the file above')
    k('press', 'up'); k('press', 'up'); until(lambda d: shown(d)['file'] == TRACKER, label='↑ stopping at the first')
    k('pulls', 'step', '1'); until(lambda d: shown(d)['file'] == MARKER, label='› going to the next')
    # Folded and opened again.
    k('pulls', 'fold', MARKER); until(lambda d: shown(d)['folded'] == [MARKER], label='folding a file')
    k('pulls', 'file', MARKER); until(lambda d: shown(d)['folded'] == [], label='a folded file opening when it is picked')

    # --- One commit's part of it, then all again.
    k('pulls', 'commit', made['head'][:7])
    d = settle(lambda d: ready(d) and shown(d)['commit'] == made['head'], label='one commit')
    assert shown(d)['changed'] == ['A ' + RECOVERY + ' +14 -0'] and shown(d)['rows'] == [RECOVERY] and shown(d)['places'] == {}, shown(d)['changed']
    snap('pullchanges-commit', mode)
    k('pulls', 'commit', 'all')
    d = settle(lambda d: ready(d) and shown(d)['commit'] == '' and len(shown(d)['changed']) == 3, label='all of it again')
    assert len(fetches()) == 1, 'everything was here: %s' % fetches()
    # From one commit to a conversation: that's in all of the changes, which come back for it.
    k('pulls', 'commit', made['head'][:7]); settle(lambda d: ready(d) and shown(d)['commit'] == made['head'], label='one commit again')
    k('pulls', 'thread', a)
    d = settle(lambda d: ready(d) and shown(d)['commit'] == '', label='a conversation from there')
    assert len(shown(d)['changed']) == 3 and shown(d)['file'] == TRACKER and shown(d)['places'][TRACKER]['lines'], (shown(d)['changed'], shown(d)['file'])

    # --- A new commit is pushed: the next read brings it, and the changes with it.
    branch = Branch()
    g(branch.root, 'fetch', '-q', 'origin', 'refs/pull/15/head')
    branch.go(made['head'])
    last = branch.commit('refactor: name the count', {TRACKER: TRACKER_NEW.replace('recovering', 'returning')}, minutes=2)
    branch.push('refs/pull/15/head')
    hub.pages[15].update(head=last, files=changed(branch.root, made['base'], last))
    hub.pages[15]['timeline'].append(commit(last, 'refactor: name the count', 'sungho-lee', 2))
    k('pulls', 'reload')
    d = settle(lambda d: ready(d) and len(fetches()) == 2, label='the new commit')
    until(lambda d: shown(d)['files'][0].startswith('M ' + TRACKER) and shown(d)['changed'][0] == shown(d)['files'][0].rsplit(' ', 1)[0], label='the new changes')
    # The conversation is still under its line: GitHub says where that is now.
    assert shown(settle(ready))['places'][TRACKER]['lines'], 'the conversations are placed again'

    # --- More lines around the changes than GitHub shows: it takes comments on its three only, and each file has its own. (One line
    # is changed near the top of one file, one near the end of the other: with ten lines around them their diffs are as long.)
    branch = Branch()
    lines = lambda *new: ''.join('line %d%s\n' % (i, ' is new' if i in new else '') for i in range(1, 61))
    start = branch.commit('docs: three files', {'docs/%s.md' % name: lines() for name in ('END', 'GAP', 'TOP')}, 'minji-park', 100)
    head = branch.commit('docs: a line in each', {'docs/END.md': lines(57), 'docs/GAP.md': lines(20, 32), 'docs/TOP.md': lines(4)}, 'minji-park', 90)
    branch.push('refs/pull/16/head')
    hub.pages[16] = page(head=head, base=start, files=changed(branch.root, start, head))
    set_setting('KaernDiffContext', 10)
    open_page(16)
    k('pulls', 'side', 'changes')
    settle(lambda d: ready(d) and shown(d)['changed'] == ['M docs/END.md +1 -1', 'M docs/GAP.md +2 -2', 'M docs/TOP.md +1 -1'], label='a line in each')
    def takes(name, line):
        """Whether the "+" for a comment shows on a line."""
        k('pulls', 'plus', 'new', line, 'docs/%s.md' % name)
        return 'plus' in settle()['driver']['frames']
    found = {}
    for name, some in (('END', (50, 53, 54, 57, 60)), ('TOP', (1, 4, 7, 8, 12))):
        k('pulls', 'file', 'docs/%s.md' % name)
        found[name] = [line for line in some if takes(name, line)]
    assert found == {'END': [54, 57, 60], 'TOP': [1, 4, 7]}, found
    k('pulls', 'plus', 'new', '0', 'docs/TOP.md')
    # Several lines: in one of GitHub's pieces, not across two that are one here.
    begun = lambda: settle()['pulls']['page']['writing']['lines']
    k('pulls', 'write', 'new', 20, 'docs/GAP.md'); k('pulls', 'extend', 'new', 23, 'docs/GAP.md')
    assert begun() == ['open RIGHT20-23 docs/GAP.md: '], begun()
    k('pulls', 'extend', 'new', 32, 'docs/GAP.md')
    assert begun() == ['open RIGHT32 docs/GAP.md: '], begun()
    k('pulls', 'leaveLines')
    set_setting('KaernDiffContext', 3)

    # --- A file that's mostly indented, a long one, and a conversation about each of three, one of them gone since.
    branch = Branch()
    start = branch.commit('docs: a list', {'docs/LIST.md': lines()}, 'minji-park', 80)
    head = branch.commit('docs: indent the list', {'docs/LIST.md': lines(9).replace('line 2', '    line 2'), 'docs/LONG.md': ''.join('entry %d\n' % i for i in range(1, 2501))}, 'minji-park', 70)
    branch.push('refs/pull/17/head')
    about = lambda path, line: thread(path, line, [text('minji-park', 'About this one', 60, 'PRRC')])
    hub.pulls.append(pull(17, 'docs: indent the list', 'minji-park', 'docs/lists', opened=80, updated=1))
    hub.pages[17] = page(head=head, base=start, files=changed(branch.root, start, head), threads=[about('docs/LIST.md', 9), about('docs/LONG.md', 2400), about('docs/GONE.md', 3)])
    d = open_page(17)
    first, far, gone = shown(d)['threads']
    # Whitespace, ignored and shown again before the other changes were there: they are what the setting says.
    k('pulls', 'side', 'changes')
    usual = shown(settle(lambda d: ready(d) and len(shown(d)['changed']) == 2, label='the lists'))['changed']
    k('whitespace', 'on'); d = settle(lambda d: ready(d) and shown(d)['changed'][0] == 'M docs/LIST.md +1 -1', label='without whitespace')
    k('whitespace', 'off'); settle(lambda d: ready(d) and shown(d)['changed'] == usual, label='with it')
    k('whitespace', 'on'); k('whitespace', 'off'); time.sleep(0.5)
    d = settle(ready); assert shown(d)['changed'] == usual, 'on and off again: %s' % shown(d)['changed']
    # The way from a conversation to its lines: also far down in a file, whose lines come as they're wanted. For a file that isn't in
    # the changes anymore Kaern says so.
    said = lambda d, id: 'comment ' + next(c.split(' ')[0] for c in shown(d)['writing']['comments'] if c.split(' ')[0] in {c['id'] for t in hub.pages[17]['threads'] if t['id'] == id for c in t['comments']})
    k('pulls', 'side', 'conversation'); k('pulls', 'thread', far)
    until(lambda d: shown(d)['side'] == 'changes' and said(d, far) in d['driver']['frames'], label='far down in the long file')
    snap('pullchanges-far', mode)
    k('pulls', 'side', 'conversation'); k('pulls', 'thread', gone)
    until(lambda d: toast(d) == 'GONE.md isn’t in the changes anymore', label='a file that is gone')
    assert shown(settle())['side'] == 'conversation'
    hub.pulls.pop()

    # --- Many files: in folders, a filter, and a list that follows the scrolling.
    open_page(11)
    k('pulls', 'side', 'changes')
    d = settle(lambda d: ready(d) and len(shown(d)['changed']) == 24, label='24 files')
    rows = shown(d)['rows']
    print('folders:', [r for r in rows if r[:2] in ('v ', '> ')])
    assert [r for r in rows if r.startswith('v ')] == ['v  1 0', 'v Packaging/ 1 0', 'v Sources/PowerLens/Release/ 5 0', 'v Sources/PowerLens/Settings/ 12 0', 'v Tests/PowerLensTests/ 5 0'], rows
    snap('pullchanges-many', mode)
    k('pulls', 'files', 'step')
    until(lambda d: shown(d)['rows'] == ['v Sources/PowerLens/Release/ 5 0'] + ['Sources/PowerLens/Release/Step%d.swift' % i for i in range(5)], label='the filter')
    k('pulls', 'files')
    k('pulls', 'file', 'Tests/PowerLensTests/Settings4Tests.swift')
    until(lambda d: shown(d)['file'].endswith('Settings4Tests.swift'), label='the last file')
    time.sleep(0.6); snap('pullchanges-last', mode)
    x, y = 700, 600
    k('scrollRun', x, y, 1500, 16)
    until(lambda d: shown(d)['file'] == 'NOTES.md', label='scrolled to the top: the first file is marked')
    k('scrollRun', x, y, -900, 12)
    until(lambda d: shown(d)['file'] not in ('NOTES.md', ''), label='scrolled on: the list follows')

    # --- A narrow window: the panel opens over the page from the chip in the bar, and a click on a file puts it away, off the
    # code. The toolbar and the status bar stay, however many sections the sidebar has.
    layout = lambda d: d['phase5']['layout']
    k('resize', '900', '640')
    d = settle(lambda d: 'panel' not in frames(d) and not layout(d)['overlayPanel'], label='a narrow window')
    k('overlayPanel', 'on')
    d = settle(lambda d: 'panel' in frames(d), label='the panel over the page')
    snap('pullchanges-narrow', mode)
    path = 'Packaging/' + next(r for r in shown(d)['rows'] if r.startswith('Packaging/')).split('/')[1]
    k('targetFrame', 'pullFile', path)
    x, y, w, h = target_frame('pullFile', path)
    k('click', x + w / 2, y + h / 2)
    d = settle(lambda d: shown(d)['file'] == path and not layout(d)['overlayPanel'], label='the panel out of the way of the file')
    k('resize', '1240', '700')
    d = settle(lambda d: {'panel', 'sidebar'} <= set(frames(d)), label='room for all of it, in a low window')
    for name in ('panel', 'sidebar'):
        x, y, w, h = frames(d)[name]
        assert y >= layout(d)['chromeHeight'] and y + h <= 700, '%s goes over the edge: %s' % (name, frames(d)[name])
    k('resize', '1577', '978'); settle()

    # --- No way to the remote, and commits that aren't here.
    ssh_down()
    lost = Branch()
    gone = lost.commit('docs: elsewhere', {'docs/ELSEWHERE.md': 'x\n'}, 'minji-park', 5)
    lost.push('refs/pull/14/head')
    hub.pages[14] = page(head=gone, base=made['base'], files=[file('docs/ELSEWHERE.md', 1, 0, 'ADDED')])
    open_page(14)
    k('pulls', 'side', 'changes')
    d = settle(lambda d: shown(d)['changes'].startswith('failed'), label='no way to the remote')
    print('says:', shown(d)['changes'][:160])
    assert 'couldn’t reach github.com' in shown(d)['changes']
    snap('pullchanges-failed', mode)
    ssh_down(False)
    k('pulls', 'side', 'conversation'); k('pulls', 'side', 'changes')
    settle(lambda d: ready(d) and shown(d)['changed'] == ['A docs/ELSEWHERE.md +1 -0'], label='again, with a connection')
finally:
    quit_app()
print('PULLCHANGES OK')
