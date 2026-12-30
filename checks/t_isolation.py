import json, os, plistlib, re, subprocess, sys, time; sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
# A launcher that forgets GIT_CONFIG_GLOBAL (no `open --env`): the test instance must still keep
# git's global config and credentials next to its own session file, never ~/.gitconfig or the Keychain.
SESSION = fresh_run()
STEM = SESSION[:-len('.json')]
samples.install('base', SAMPLES)
write_session(SESSION)
real = os.path.expanduser('~/.gitconfig')
def real_state():
    """When your own ~/.gitconfig was last written (None: you have none, which is fine: it must stay that way)."""
    return os.stat(real).st_mtime if os.path.exists(real) else None
real_before = real_state()
start_app('light', columns=False, git_config=False)
d = wait_launched()
# Its Dock icon has the TEST tag, so it isn't taken for your own Kaern, or for a Debug build you run yourself (DEV).
tag = d['driver']['dockTag']; print('dock tag:', tag)
assert tag == 'TEST', 'a test instance shows %r on its Dock icon' % tag
for kind in ('test', 'dev'):
    tile = shot_path('isolation-dock-tile-' + kind, 'light')
    k('dockTile', tile, kind); sync()
    assert os.path.getsize(tile) > 0, 'no picture of the %s Dock tile' % kind
genv = d['gitConfigEnvironment']; print('git config environment:', genv)
assert genv.get('GIT_CONFIG_GLOBAL') == STEM + '.gitconfig'
assert '' in genv.values() and any(v.startswith('store --file=') for v in genv.values())
print('session gitconfig:', open(STEM + '.gitconfig').read().replace('\n', ' | '))
k('summary', 'Isolation check commit'); k('commit')
settle(lambda d: git('log', '-1', '--format=%s') == 'Isolation check commit', label='the commit')
last = git('log', '-1', '--format=%an <%ae> · %s'); print('last commit:', last)
assert last.startswith('Kaern Test <test@kaern.invalid>')
k('settings', 'Git')
until(lambda d: window_open(d, ' Git'), label='the Settings window on Git')
snap('isolation-settings-git', window='Git')
k('settings', 'close')
until(lambda d: not window_open(d, ' Git'), label='the Settings window closed')
kill_app()
assert real_state() == real_before, 'the test instance wrote your ~/.gitconfig (%s, was %s)' % (real_state(), real_before)
# Started without a test session, as by a click on the icon it leaves in the Dock, the checks' app ends before it opens
# anything of yours. (Here with a home of its own, in case it doesn't end. An app KAERN_APP names is one that you run: not tried.)
with open(os.path.join(APP, 'Contents', 'Info.plist'), 'rb') as f: app_id = plistlib.load(f)['CFBundleIdentifier']
print('the app:', app_id)
if 'KAERN_APP' not in os.environ:
    assert app_id == 'com.progresshans.kaern.checks', 'the checks start an app with the ID %s' % app_id
    home = os.path.join(RUN_DIR, 'home'); os.makedirs(home, exist_ok=True)
    ended = subprocess.run([os.path.join(APP, 'Contents', 'MacOS', 'Kaern')], env={**os.environ, 'HOME': home, 'CFFIXED_USER_HOME': home},
                           stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=20 * PATIENCE)
    print('without a test session:', ended.returncode, ended.stderr.strip())
    assert ended.returncode == 0 and 'flow checks' in ended.stderr, 'it went on without a test session'
    kept = [os.path.join(folder, name) for folder, _, names in os.walk(home) for name in names]
    assert not kept, 'it wrote %s' % kept
print('ISOLATION OK')
