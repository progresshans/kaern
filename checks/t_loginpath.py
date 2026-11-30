"""t_loginpath.py [light|dark] — git and its hooks run with the login shell's PATH, as in Terminal. A pre-commit hook
that calls a tool only that PATH has (here the check's stand-in for it, `-KaernLoginPath`) lets Kaern's commit through,
and the tool ran. Without the login shell's PATH, git ran with the short one a Mac app gets, and the hook failed with
"command not found".

The PATH is held back at first, as a login shell that takes its time (`-KaernLoginPathHeld YES`, given with
`loginPath`): the repositories load without it, and a commit started meanwhile waits for it."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
TOOLS = os.path.join(RUN_DIR, 'login-tools')
MARK = os.path.join(RUN_DIR, 'hook-tool-ran')
NEW = 'login-path-check.txt'
SUMMARY = 'Check the login PATH'


def prepare():
    """A tool in a folder only the stand-in PATH has, a pre-commit hook that runs it, and a new file to commit."""
    os.makedirs(TOOLS, exist_ok=True)
    tool = os.path.join(TOOLS, 'kaern-check-hook-tool')
    with open(tool, 'w') as f: f.write('#!/bin/sh\ntouch %s\n' % MARK)
    os.chmod(tool, 0o755)
    hook = os.path.join(PL, '.git', 'hooks', 'pre-commit')
    with open(hook, 'w') as f: f.write('#!/bin/sh\nkaern-check-hook-tool\n')
    os.chmod(hook, 0o755)
    with open(os.path.join(PL, NEW), 'w') as f: f.write('made for the login PATH check\n')
    if os.path.exists(MARK): os.remove(MARK)


# Every tab is past its first load while the login shell hasn't answered: reading a repository starts no hook.
d = launch_prepared(mode, prepare=prepare, extra=['-KaernLoginPath', TOOLS + ':/usr/bin:/bin', '-KaernLoginPathHeld', 'YES'])
assert d['driver']['loginPathHeld'], 'the login PATH is still held back'
show_tab('powerlens')
d = settle(label='powerlens')
assert d['phase5']['history']['commits'] > 0 and d['driver']['loginPathHeld'], 'history shows before the login PATH comes'
k('unstageAll')
settle(lambda d: not d['active']['staged'], label='nothing staged')
k('stage', NEW)
settle(lambda d: d['active']['staged'] == [NEW], label='%s staged' % NEW)
k('summary', SUMMARY)
k('commit')
# The commit waits for the PATH (with Kaern's own, its hook would fail now), and goes through once it's there.
sync()
assert git('log', '-1', '--format=%s') != SUMMARY and not os.path.exists(MARK), 'the commit waits for the login PATH'
k('loginPath')
d = settle(lambda d: git('log', '-1', '--format=%s') == SUMMARY, seconds=60, label='the commit, its hook through')
assert not d['driver']['loginPathHeld']
assert os.path.exists(MARK), 'the hook ran the tool'
assert git('show', '--name-only', '--format=', 'HEAD') == NEW
print('the hook found kaern-check-hook-tool on the login PATH; committed', git('rev-parse', '--short', 'HEAD'))
quit_app()
print('LOGIN PATH OK')
