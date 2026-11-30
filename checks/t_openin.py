"""t_openin.py [light|dark] — Open (ScreenOpenIn). The toolbar's Open button opens the repository in the default editor
(Finder when none is installed), and its ▾ lists the editors, the agents (Claude Code, Codex… as installed), Finder and
the terminal; ⌥E ⌥O ⌥T do the same, but not while text is typed. Review's Open button opens a file at its first change
(so does ⌘↓), and for a commit's file its ▾ has Open Version at…, a read-only copy of that version (for a file the
commit deleted, the version before, which its right-click menu also blames). Settings › Open In
picks the editor, leaves editors and agents out of the menus, and adds apps, commands and links (Customize Menu…).

A test instance opens nothing: it notes what it would have opened (the dump's `opened`). What is installed differs from
Mac to Mac (the dump's `openIn`), so the check goes by that, and adds three of its own (an app, a command, a link)."""
import json, os, shlex, stat, sys, urllib.parse
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
# Editors that open a file at a line: VS Code and its forks by their file links, Xcode with xed (OpenIn).
AT_LINE = {'com.microsoft.VSCode', 'com.microsoft.VSCodeInsiders', 'com.todesktop.230313mzl4w4u92', 'com.exafunction.windsurf',
           'com.apple.dt.Xcode'}
ITEMS = os.path.join(RUN_DIR, 'openin-items.json')
OWN = '&token=YWJjZA==&mode='  # what Check Link's query writes itself
# Added in Settings › Open In: a command for the terminal, a link no app takes, and an app only for files. The link
# writes a value ending in "=" (Base64 padding) and an empty item itself: those stay, while the items its names leave
# empty go.
CUSTOM = [
    {'id': 'check-command', 'name': 'Check Agent', 'way': 'terminal', 'command': 'check-agent --in {folder} {file}'},
    {'id': 'check-link', 'name': 'Check Link', 'way': 'link',
     'link': 'kaerncheck://open?folder={folder}&file={file}&line={line}&q={prompt}&token=YWJjZA==&mode='},
    {'id': 'check-app', 'name': 'Check App', 'way': 'app', 'app': 'com.apple.TextEdit', 'forRepositories': False},
]


def opened(d): return d['driver']['opened']


def sh(text):
    """Quoted for the shell as Kaern quotes a command's {folder} and {file}."""
    return "'" + text.replace("'", "'\\''") + "'"


def agent_rows(items):
    """An Open menu's agents: the rows between the editors and Finder (or the file's apps and what follows)."""
    return [(i['title'], i['hint']) for i in items if 'title' in i and i['title'] in AGENT_NAMES]


def frame(name):
    """Where the view that reports itself as `name …` is (the driver's frames), once it's on screen."""
    def find(d): return next((value for key, value in d['driver']['frames'].items() if key.startswith(name + ' ')), None)
    return find(until(find, label=name + ' on screen'))


def center(f): return str(f[0] + f[2] / 2), str(f[1] + f[3] / 2)


def menu_items(*spec):
    if os.path.exists(ITEMS): os.remove(ITEMS)
    k('menuItems', ITEMS, *spec); sync()
    with open(ITEMS) as f: return json.load(f)


def opens(label, *command):
    """Runs the command and returns what it opened (one thing)."""
    k('openClear')
    k(*command)
    d = until(lambda d: len(opened(d)) > 0, label=label)
    return opened(d)


def copied(done, commit, path):
    """The read-only copy that Open Version at… opened: named after `commit`, with `path` as it is there."""
    copy = done[0].split(' ', 1)[1]
    if copy.rsplit(':', 1)[-1].isdigit(): copy = copy.rsplit(':', 1)[0]
    name, ext = os.path.splitext(os.path.basename(path))
    assert os.path.basename(copy) == '%s (%s)%s' % (name, commit[:7], ext), copy
    assert os.stat(copy).st_mode & (stat.S_IWUSR | stat.S_IWGRP | stat.S_IWOTH) == 0, 'the copy can be written to'
    with open(copy) as f: assert f.read().strip() == git('show', '%s:%s' % (commit, path)), 'the copy is not that version'


launch_prepared(mode)
show_tab('powerlens')
repo = os.path.realpath(PL)
info = full_dump()['driver']['openIn']; print('installed:', info)
editors, terminal = info['editors'], info['terminal']
agents = info['agents']
AGENT_NAMES = {a['name'] for a in agents} | {c['name'] for c in CUSTOM}
assert info['repositoryApp'] == (info['editor'] or 'com.apple.finder'), 'the button opens in the editor, else Finder: %s' % info
snap('openin-toolbar', mode)

# The toolbar's button: the repository in the default editor (Finder without one).
done = opens('the Open button', 'click', *center(frame('openButton')))
print('Open button:', done)
assert done == [('finder ' if not editors else info['editor'] + ' ') + repo], done

# Its ▾: a header, the editors (⌥E on the button's), the agents found here, Finder ⌥O, the terminal ⌥T, Copy Path,
# Default Editor ▸, Customize Menu…. Nothing is indented: no ✓ column, and the rows without an app have no icon, so
# their titles start where the icons do. The one ✓ is the default editor's, in Default Editor ▸.
items = menu_items('openIn')
print('▾:', [(i.get('title') or i.get('header') or '—', i.get('hint', ''), i.get('key', ''), i.get('on', False)) for i in items])
assert items[0].get('header') == 'powerlens' and not items[0]['stateColumn'], items[0]
choices = [i for i in items if 'title' in i]
PLAIN = ('Copy Path', 'Default Editor', 'Customize Menu…')
assert all(i['icon'] for i in choices if i['title'] not in PLAIN), [i['title'] for i in choices if not i['icon']]
assert not any(i['icon'] for i in choices if i['title'] in PLAIN), 'a row without an app has an icon'
assert not any(i['on'] for i in choices), 'a ✓ outside Default Editor: %s' % [i['title'] for i in choices if i['on']]
keyed = [i['title'] for i in choices if i['key'] == '⌥E']
assert len(keyed) == (1 if editors else 0), keyed
rows = [i for i in choices if i['title'] not in ('Finder',) + PLAIN and i['title'] not in AGENT_NAMES and i['key'] != '⌥T']
assert len(rows) == len(editors), rows
assert agent_rows(items) == [(a['name'], a['note']) for a in agents], ('the agents found', agent_rows(items), agents)
finder = next(i for i in choices if i['title'] == 'Finder'); assert finder['key'] == '⌥O', finder
shell = next(i for i in choices if i['key'] == '⌥T')
assert any(i['title'] == 'Copy Path' for i in choices) and choices[-1]['title'] == 'Customize Menu…', choices[-1]
default = next((i for i in choices if i['title'] == 'Default Editor'), None)
assert (default is not None) == (len(editors) > 1), default
if default:
    assert len(default['submenu']) == len(editors), default
    assert [s['title'] for s in default['submenu'] if s['on']] == keyed, 'the ✓ in Default Editor is on the ⌥E editor'
menu_snap('openin-menu', 'menu', 'openIn', str(sum(frame('openMenu')[0:3:2])), str(sum(frame('openMenu')[1:4:2]) + 4), 'right')

assert opens('▾ › Finder', 'menuRun', 'openIn | Finder') == ['finder ' + repo]
assert opens('▾ › the terminal', 'menuRun', 'openIn | ' + shell['title']) == [terminal + ' ' + repo]
quoted = urllib.parse.quote(repo, safe='/')
# The agents Kaern knows, as far as they're installed here: by their links, or their command in the terminal.
ids = [a['id'] for a in agents]
for agent in agents:
    done = opens('▾ › ' + agent['id'], 'menuRun', 'openIn | %s — %s' % (agent['name'], agent['note'])); print(agent['id'] + ':', done)
    if agent['id'] == 'claude.app': assert done == ['link claude://code/new?folder=' + quoted], done
    elif agent['id'] == 'claude.terminal':  # Claude Code's own handler while it's set up, else claude in the terminal
        assert done in (['link claude-cli://open?cwd=' + quoted], ['terminal %s %s claude' % (terminal, repo)]), done
    elif agent['id'] == 'codex.app': assert done == ['link codex://threads/new?path=' + quoted], done
    elif agent['id'] == 'codex.terminal': assert done == ['terminal %s %s codex' % (terminal, repo)], done

# Settings › Open In adds three: the command and the link show for a repository, the app only for files.
set_setting('KaernOpenCustom', json.dumps(CUSTOM, separators=(',', ':')))
until(lambda d: [a['id'] for a in d['driver']['openIn']['agents']][-2:] == ['check-command', 'check-link'], label='the added ones')
items = menu_items('openIn')
assert agent_rows(items)[-2:] == [('Check Agent', 'Terminal'), ('Check Link', 'Link')], agent_rows(items)
assert opens('▾ › Check Agent', 'menuRun', 'openIn | Check Agent — Terminal') == \
    ['terminal %s %s check-agent --in %s ' % (terminal, repo, sh(repo))]
assert opens('▾ › Check Link', 'menuRun', 'openIn | Check Link — Link') == ['link kaerncheck://open?folder=' + quoted + OWN]
# What Settings leaves out goes from the menu, but never the default editor.
hide = ['check-link'] + editors[1:2] + editors[:1]
set_setting('KaernOpenHidden', json.dumps(hide, separators=(',', ':')))
until(lambda d: 'check-link' not in [a['id'] for a in d['driver']['openIn']['agents']], label='Check Link left out')
titles = [i['title'] for i in menu_items('openIn') if 'title' in i]
assert 'Check Link' not in titles and 'Check Agent' in titles, titles
assert full_dump()['driver']['openIn']['shownEditors'] == editors[:1] + editors[2:], 'the second editor left out, the default kept'
set_setting('KaernOpenHidden', None)
# Customize Menu… opens Settings › Open In.
k('menuRun', 'openIn | Customize Menu…')
until(lambda d: window_open(d, 'Open In'), label='Settings › Open In')
k('settings', 'close')
until(lambda d: not window_open(d, 'Open In'), label='the Settings window closed')

# ⌥O ⌥T ⌥E as in GitKraken, through the menus the way a real key goes.
k('openClear')
k('key', 'o', 'option', 'through', 'ø'); k('key', 't', 'option', 'through', '†'); k('key', 'e', 'option', 'through', '´')
d = until(lambda d: len(opened(d)) == (3 if editors else 2), label='⌥O ⌥T ⌥E')
print('⌥O ⌥T ⌥E:', opened(d))
assert opened(d) == ['finder ' + repo, terminal + ' ' + repo] + ([info['editor'] + ' ' + repo] if editors else []), opened(d)
# While a field has the keyboard, ⌥O types ø there and opens nothing.
k('key', 'f', 'cmd')
until(lambda d: d['driver']['typing'], label='the search field has the keyboard')
k('openClear')
k('key', 'o', 'option', 'through', 'ø')
d = until(lambda d: 'ø' in d['driver']['fieldText'], label='⌥O typed ø in the search field')
assert opened(d) == [], 'a key typed in a field opened %s' % opened(d)
k('search', 'off')
until(lambda d: not d['driver']['typing'], label='the search field closed')

# Review's Open button: the file in the editor at its first change (line 16 of the sample's ci.yml); ⌘↓ too.
CI = '.github/workflows/ci.yml'
k('select', 'wip'); k('review', 'one', CI)
settle(lambda d: (d['active']['review'] or {}).get('path') == CI, label='Review shows ' + CI)
snap('openin-review', mode)
done = opens('Review’s Open button', 'click', *center(frame('openFile')))
print('file button:', done)
app, place = done[0].split(' ', 1)
assert place == os.path.join(repo, CI) + (':16' if app in AT_LINE else ''), done
assert app == (info['editor'] or app), 'a text file opens in the editor: %s' % done
assert opens('⌘↓', 'press', 'down', 'command', 'through') == done
items = menu_items('openFile', CI)
print('file ▾:', [(i.get('title') or i.get('header') or '—', i.get('hint', ''), i.get('key', ''), i.get('on', False)) for i in items])
assert items[0].get('header') == 'ci.yml' and not items[0]['stateColumn'], items[0]
rows = [i for i in items if 'title' in i]
assert all(i['icon'] != (i['title'] in ('Show in Finder', 'Copy Path')) for i in rows), 'icons on the apps only'
assert not any(i['on'] for i in rows), 'a ✓ in a file’s ▾'
first = rows[0]; assert first['key'] == '⌘↓' and first['enabled'], first
assert not any(i.get('title', '').startswith('Open Version at') for i in items), 'a working-copy file has no commit version'
# The agents for files: Kaern's, then the three added (the app only here).
assert agent_rows(items) == [(a['name'], a['note']) for a in agents] + [('Check Agent', 'Terminal'), ('Check Link', 'Link'), ('Check App', '')], \
    agent_rows(items)
button = frame('openFileMenu')
menu_snap('openin-filemenu', 'menu', 'openFile', CI, str(button[0] + button[2]), str(button[1] + button[3] + 4), 'right')
assert opens('▾ › Show in Finder', 'menuRun', 'openFile ' + CI + ' | Show in Finder') == ['reveal ' + os.path.join(repo, CI)]
# A file's path, line and “@path” prompt go into the added command and link; the app opens the file.
full = os.path.join(repo, CI)
assert opens('file ▾ › Check Agent', 'menuRun', 'openFile ' + CI + ' | Check Agent — Terminal') == \
    ['terminal %s %s check-agent --in %s %s' % (terminal, repo, sh(repo), sh(full))]
link = opens('file ▾ › Check Link', 'menuRun', 'openFile ' + CI + ' | Check Link — Link')
assert link == ['link kaerncheck://open?folder=%s&file=%s&line=16&q=%s%s' % (quoted, urllib.parse.quote(full, safe='/'),
                                                                             urllib.parse.quote('@' + CI + ' ', safe='/'), OWN)], link
assert opens('file ▾ › Check App', 'menuRun', 'openFile ' + CI + ' | Check App') == ['com.apple.TextEdit ' + full]
# Its row's right-click menu: Open in <that app> (⌘↓) and Open With ▸ the others and the agents.
row = menu_items('file', CI)
open_in = next(i for i in row if i.get('title', '').startswith('Open in ')); assert open_in['key'] == '⌘↓', open_in
with_menu = next(i for i in row if i.get('title') == 'Open With')
assert [s['title'] for s in with_menu['submenu'] if 'title' in s][-3:] == ['Check Agent', 'Check Link', 'Check App'], with_menu

# All Files: each file's header has the button.
k('review', 'all')
settle(lambda d: (d['active']['review'] or {}).get('all'), label='All Files')
frame('openFile')
snap('openin-allfiles', mode)

# A commit's file: Open Version at… opens a read-only copy of that version, named after the commit.
k('review', 'off'); k('select', '1'); k('review', 'all')
d = settle(lambda d: d['active']['selection'].startswith('commit 1 ') and d['active']['reviewFiles'], label='commit 1 in Review')
path = d['active']['reviewFiles'][0]['path']
commit = d['active']['selection'].split()[2]  # "commit 1 e7b7dd2"
k('review', 'one', path)
settle(lambda d: (d['active']['review'] or {}).get('path') == path, label='commit 1 › ' + path)
items = menu_items('openFile', path)
version = next(i for i in items if i.get('title', '').startswith('Open Version at ')); print('version item:', version)
short = version['title'].rsplit(' ', 1)[1]
assert version['hint'] == 'Read-only copy' and not version['icon'] and commit.startswith(short), (version, commit)
menu_snap('openin-versionmenu', 'menu', 'openFile', path, str(sum(frame('openFileMenu')[0:3:2])),
          str(sum(frame('openFileMenu')[1:4:2]) + 4), 'right')
done = opens('Open Version at ' + short, 'menuRun', 'openFile ' + path + ' | ' + version['title'])
print('version:', done)
copied(done, commit, path)
right = menu_items('commitFile', '1', path)
assert any(i.get('title', '') == version['title'] for i in right), 'the commit file’s right-click menu has Open Version at…'

# A file a commit deleted isn't in that commit: Review's ▾ and the file's right-click menu open it, and the menu blames
# it, as it was before (the parent), also while Review shows something else (a compare with the working copy).
GONE = 'CHANGELOG.md'
assert git('ls-files', '--', GONE) == GONE and git('status', '--porcelain', '--', GONE) == '', 'CHANGELOG.md unchanged'
git('rm', '-q', '--', GONE)
git('-c', 'user.name=HH', '-c', 'user.email=hh@kaern.invalid', 'commit', '-q', '-m', 'Remove the changelog', '--', GONE)
gone_at, before = git('rev-parse', '--short=7', 'HEAD'), git('rev-parse', '--short=7', 'HEAD^')
settle(lambda d: d['active']['head'] == gone_at, label='the deletion committed')
k('review', 'off'); k('pick', gone_at); k('review', 'all')
settle(lambda d: d['active']['selection'].split()[2:] == [gone_at] and d['active']['reviewFiles'], label='the deletion in Review')
k('review', 'one', GONE)
settle(lambda d: (d['active']['review'] or {}).get('path') == GONE, label='Review › ' + GONE)
assert next(i for i in menu_items('openFile', GONE) if i.get('title', '').startswith('Open Version at '))['title'] == \
    'Open Version at ' + before, 'Review’s ▾ opens the version before'
right = [i['title'] for i in menu_items('commitFile', gone_at, GONE) if 'title' in i]
print('deleted file, right-click:', right)
assert 'Blame at ' + before in right and 'Open Version at ' + before in right, right
copied(opens('right-click › Open Version at ' + before, 'menuRun', 'commitFile %s %s | Open Version at %s' % (gone_at, GONE, before)),
       before, GONE)
first = next(t for t in right if t.startswith('Open in '))  # not on disk: the version before
copied(opens('right-click › ' + first, 'menuRun', 'commitFile %s %s | %s' % (gone_at, GONE, first)), before, GONE)
k('compareWorking', gone_at)
settle(lambda d: d['active']['reviewFiles'] and GONE not in [f['path'] for f in d['active']['reviewFiles']],
       label='Review on a compare with the working copy')
right = [i['title'] for i in menu_items('commitFile', gone_at, GONE) if 'title' in i]
assert 'Blame at ' + before in right and 'Open Version at ' + before in right, ('Review showing a compare', right)
k('menuRun', 'commitFile %s %s | Blame at %s' % (gone_at, GONE, before))
d = settle(lambda d: (d['active']['phase4'].get('explore') or {}).get('blameAt') == before
           and d['active']['phase4']['explore']['chunks'], label='the blame before the deletion')
print('deleted file, blame:', d['active']['phase4']['explore']['chunks'][:3])
k('closeScreen'); k('review', 'off')

# Settings › Open In: the editor, the terminal, and the list — Kaern's, then the added ones; + opens the sheet.
k('settings', 'Open In')
until(lambda d: window_open(d, 'Open In'), label='the Settings window on Open In')
snap('openin-settings', window='Open In')
before = len(full_dump()['driver']['visibleWindows'])
k('openInSheet')
until(lambda d: len(d['driver']['visibleWindows']) > before, label='the + sheet')
snap('openin-sheet', window='sheet Open In')
k('settings', 'close')
until(lambda d: not window_open(d, 'Open In'), label='the Settings window closed')
# Another editor moves the button to it.
if len(editors) > 1:
    other = editors[1]
    set_setting('KaernOpenEditor', other)
    d = until(lambda d: d['driver']['openIn']['repositoryApp'] == other, label='the button follows the setting')
    k('review', 'off')
    assert opens('the Open button, another editor', 'click', *center(frame('openButton'))) == [other + ' ' + repo]
    choices = [i for i in menu_items('openIn') if 'title' in i]
    moved = [i['title'] for i in choices if i['key'] == '⌥E']
    ticked = [s['title'] for s in next(i for i in choices if i['title'] == 'Default Editor')['submenu'] if s['on']]
    assert moved != keyed and ticked == moved, ('⌥E and the ✓ follow the setting', keyed, moved, ticked)
quit_app()
print('OPEN IN OK')
