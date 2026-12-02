"""t_tags.py [light|dark] — a tag's right-click menu deletes it. Delete takes it from here: ⌘Z makes it again with the
object it had (an annotated tag keeps its message), ⇧⌘Z deletes it again. Delete Here and on origin… asks first, then
takes it from the remote too; a tag the remote doesn't have goes from here only. Menus are read and chosen through
`menuItems` and `menuRun`."""
import json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
from k5 import _file
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
PUSHED, LOCAL = 'v-check-pushed', 'v-check-local'
WHO = ['-c', 'user.name=HH', '-c', 'user.email=hh@kaern.invalid']


def prepare():
    """Two annotated tags on HEAD: one pushed to origin, one only here."""
    git(*WHO, 'tag', '-a', PUSHED, '-m', 'Pushed for the check')
    git(*WHO, 'tag', '-a', LOCAL, '-m', 'Only here')
    git('push', '-q', 'origin', 'refs/tags/' + PUSHED)


_menus = [0]


def menu(name):
    """The tag's right-click menu: {title: (hint, enabled)}."""
    _menus[0] += 1
    os.makedirs(REPLIES, exist_ok=True)
    path = os.path.join(REPLIES, 'tag-%d-%d.json' % (os.getpid(), _menus[0]))
    k('menuItems', path, 'tag', name)
    return {i['title']: (i['hint'], i['enabled']) for i in json.loads(_file(path)) if 'title' in i}


def here(name): return git('rev-parse', '--verify', '-q', 'refs/tags/' + name)
def on_origin(name): return git('ls-remote', '--tags', 'origin', 'refs/tags/' + name) != ''


launch_prepared(mode, prepare=prepare)
show_tab('powerlens')
settle(label='powerlens')
pushed = here(PUSHED)
assert pushed and git('cat-file', '-t', pushed) == 'tag' and on_origin(PUSHED) and here(LOCAL) and not on_origin(LOCAL)

items = menu(PUSHED)
print('menu:', items)
assert items['Delete'] == ('', True), items
assert items['Delete Here and on origin…'] == ('', True), items

# Delete: gone from here, still on origin; ⌘Z makes the same annotated tag again, ⇧⌘Z deletes it again.
k('menuRun', 'tag', PUSHED, '|', 'Delete')
d = settle(lambda d: not here(PUSHED), label='%s deleted here' % PUSHED)
assert toast(d) == 'Deleted %s · ⌘Z brings it back' % PUSHED, toast(d)
assert on_origin(PUSHED), 'Delete leaves the remote’s'
k('undo')
settle(lambda d: here(PUSHED) == pushed, label='⌘Z making it again')
assert git('cat-file', '-t', PUSHED) == 'tag' and 'Pushed for the check' in git('cat-file', '-p', PUSHED)
k('redo')
settle(lambda d: not here(PUSHED), label='⇧⌘Z deleting it again')
k('undo')
settle(lambda d: here(PUSHED) == pushed, label='⌘Z once more')
print('Delete, ⌘Z, ⇧⌘Z, ⌘Z: the tag as it was')

# Delete Here and on origin…: a question, then gone from both.
k('menuRun', 'tag', PUSHED, '|', 'Delete Here and on origin…')
d = until(lambda d: (d['active']['confirmation'] or {}).get('title') == 'Delete %s here and on origin?' % PUSHED, label='the question')
snap('tags-delete-everywhere', mode)
k('confirm')
d = settle(lambda d: not here(PUSHED) and not on_origin(PUSHED), label='%s gone here and on origin' % PUSHED)
assert toast(d) == 'Deleted %s here and on origin' % PUSHED, toast(d)
print('Delete Here and on origin…:', toast(d))

# A tag origin doesn't have: it goes from here, and the toast says origin didn't have it.
k('menuRun', 'tag', LOCAL, '|', 'Delete Here and on origin…')
until(lambda d: (d['active']['confirmation'] or {}).get('title') == 'Delete %s here and on origin?' % LOCAL, label='the question')
k('confirm')
d = settle(lambda d: not here(LOCAL), label='%s gone here' % LOCAL)
assert toast(d) == 'Deleted %s · origin didn’t have it' % LOCAL, toast(d)
print('a tag only here:', toast(d))
quit_app()
print('TAGS OK')
