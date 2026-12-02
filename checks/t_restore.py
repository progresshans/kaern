"""t_restore.py [light|dark] — a commit's file has Restore Version at… in its right-click menu: the file as that commit
has it goes into the working copy, unstaged (the index keeps HEAD's). Its own changes go to Stashes first, and ⌘Z puts
them back (⇧⌘Z restores again). A file the commit deleted restores the version before, from the parent. A file that a
staged deletion left on disk (`git rm --cached`) is a file of its own: Restore Version and Discard keep it too, and ⌘Z
brings it back. Menus are read and chosen through `menuItems` and `menuRun`."""
import json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
from k5 import _file
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
WHO = ['-c', 'user.name=HH', '-c', 'user.email=hh@kaern.invalid']
F, G = 'restore-check.txt', 'restore-gone.txt'
made = {}


def write(path, text):
    with open(os.path.join(PL, path), 'w') as f: f.write(text)


def read(path):
    full = os.path.join(PL, path)
    if not os.path.exists(full): return None
    with open(full) as f: return f.read()


def prepare():
    """Three commits on top: a adds F and G, b changes F, c deletes G. F then has a change of its own."""
    write(F, 'one\n'); write(G, 'gee\n')
    git('add', '--', F, G); git(*WHO, 'commit', '-q', '-m', 'Add the restore samples', '--', F, G)
    made['a'] = git('rev-parse', '--short=7', 'HEAD')
    write(F, 'two\n'); git(*WHO, 'commit', '-q', '-m', 'Change the restore sample', '--', F)
    made['b'] = git('rev-parse', '--short=7', 'HEAD')
    git('rm', '-q', '--', G); git(*WHO, 'commit', '-q', '-m', 'Remove the second restore sample', '--', G)
    made['c'] = git('rev-parse', '--short=7', 'HEAD')
    write(F, 'local\n')


_menus = [0]


def titles(commit, path):
    _menus[0] += 1
    os.makedirs(REPLIES, exist_ok=True)
    out = os.path.join(REPLIES, 'restore-%d-%d.json' % (os.getpid(), _menus[0]))
    k('menuItems', out, 'commitFile', commit, path)
    return [i['title'] for i in json.loads(_file(out)) if 'title' in i]


def pick(commit):
    k('pick', commit)
    return settle(lambda d: d['active']['selection'].split()[2:] == [commit], label='commit ' + commit)


launch_prepared(mode, prepare=prepare)
show_tab('powerlens')
settle(label='powerlens')
a, b, c = made['a'], made['b'], made['c']
k('review', 'off')

# A file with a change of its own, from the commit that added it.
pick(a)
items = titles(a, F)
print('menu:', items)
assert 'Restore Version at ' + a in items, items
k('menuRun', 'commitFile %s %s | Restore Version at %s' % (a, F, a))
d = settle(lambda d: read(F) == 'one\n', label='%s as %s has it' % (F, a))
assert git('show', ':' + F) == 'two', 'the index keeps HEAD’s'
assert toast(d) == 'Restored %s from %s · Kaern kept your changes in Stashes' % (F, a), toast(d)
assert git('stash', 'list', '-n', '1', '--format=%s').endswith('Before restoring %s from %s' % (F, a))
snap('restore-version', mode)
k('undo')
settle(lambda d: read(F) == 'local\n', label='⌘Z: its own change back')
assert 'Before restoring' not in git('stash', 'list', '--format=%s'), 'the kept copy is dropped'
k('redo')
settle(lambda d: read(F) == 'one\n', label='⇧⌘Z: restored again')
k('undo')
settle(lambda d: read(F) == 'local\n', label='⌘Z once more')
print('restore, ⌘Z, ⇧⌘Z, ⌘Z: %r' % read(F))

# A file the commit deleted: the version before, from the parent, as a new file.
pick(c)
items = titles(c, G)
assert 'Restore Version at ' + b in items, items
k('menuRun', 'commitFile %s %s | Restore Version at %s' % (c, G, b))
d = settle(lambda d: read(G) == 'gee\n', label='%s back' % G)
assert toast(d) == 'Restored %s from %s' % (G, b), toast(d)
assert git('status', '--porcelain', '--', G) == '?? ' + G
k('undo')
settle(lambda d: read(G) is None, label='⌘Z: %s gone again' % G)
print('a deleted file: restored from %s, ⌘Z took it back' % b)

# `git rm --cached` takes F out of the index and leaves it on disk: git lists the path twice from then on, as a staged
# deletion and as an untracked file. Restore Version and Discard put another file there; the one on disk is kept.
git('rm', '-q', '--cached', '--', F)
LEFT = 'D  %s\n?? %s' % (F, F)
settle(label='the staged deletion')
assert git('status', '--porcelain', '--', F) == LEFT, git('status', '--porcelain', '--', F)
pick(a)
k('menuRun', 'commitFile %s %s | Restore Version at %s' % (a, F, a))
d = settle(lambda d: read(F) == 'one\n', label='%s as %s has it, over the file left on disk' % (F, a))
assert toast(d) == 'Restored %s from %s · Kaern kept your changes in Stashes' % (F, a), toast(d)
k('undo')
settle(lambda d: read(F) == 'local\n', label='⌘Z: the file left on disk is back')
assert git('status', '--porcelain', '--', F) == LEFT, git('status', '--porcelain', '--', F)
k('discard', F)
d = settle(lambda d: read(F) == 'two\n', label='Discard: HEAD’s file')
assert git('status', '--porcelain', '--', F) == '', git('status', '--porcelain', '--', F)
k('undo')
settle(lambda d: read(F) == 'local\n', label='⌘Z: the file left on disk is back again')
assert git('status', '--porcelain', '--', F) == LEFT, git('status', '--porcelain', '--', F)
assert 'Before ' not in git('stash', 'list', '--format=%s'), 'the kept copies are dropped'
print('a file a staged deletion left on disk: kept through Restore Version and Discard, ⌘Z brought it back')
quit_app()
print('RESTORE OK')
