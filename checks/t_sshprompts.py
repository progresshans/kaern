"""t_sshprompts.py [light|dark] — what ssh asks, Kaern asks you (GitAskpass). A stand-in ssh (core.sshCommand) asks
through SSH_ASKPASS as ssh does: first about a host it hasn't seen, then for its key's passphrase. Fetch shows each
question in Kaern's window: Connect, a wrong passphrase asked again, the right one remembered (in memory: a test
instance never touches the Keychain). The next Fetch asks nothing. Cancel ends a fetch without an alert. Auto-fetch
never shows the window: a locked key fails it, says so, and pauses it.

Two fetches at once with one key whose saved passphrase no longer fits (two tabs): Kaern asks, once, and both go
through. Each ssh's second question has to count as its own retry: counted per key alone, each read as the other's
first, the saved passphrase went out again and again, and both fetches failed without a question."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from k5 import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
STATE = os.path.join(RUN_DIR, 'fake-ssh')
KEY = os.path.join(STATE, 'id_check')
SECRET = 'check passphrase'
REMOTE = 'sshcheck'
# A second repository that fetches through the same stand-in, with the same key.
OTHER_TAB = 'recipe-box'
OTHER = os.path.join(SAMPLES, OTHER_TAB)
NEW_SECRET = 'the new passphrase'
SCRIPT = r'''#!/bin/sh
# A stand-in for ssh (ssh.variant simple: `fake-ssh host command`): asks what ssh asks, through the asker in
# SSH_ASKPASS, then runs git's command here.
STATE='@STATE@'
echo run >> "$STATE/runs"
host=$1
for last; do :; done
if [ ! -f "$STATE/known" ]; then
  answer=$("$SSH_ASKPASS" "The authenticity of host '$host (192.0.2.7)' can't be established.
ED25519 key fingerprint is SHA256:KaernCheckKaernCheckKaernCheckKaernCheck00.
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? ")
  if [ "$answer" != yes ]; then echo "Host key verification failed." >&2; exit 255; fi
  touch "$STATE/known"
fi
i=0
while [ $i -lt 3 ]; do
  answer=$("$SSH_ASKPASS" "Enter passphrase for key '$STATE/id_check': ") || break
  # A moment between the answer and what comes of it (`slow`), so two of these at once ask in turn.
  if [ -f "$STATE/slow" ]; then sleep "$(cat "$STATE/slow")"; fi
  if [ "$answer" = "$(cat "$STATE/passphrase")" ]; then
    echo unlocked >> "$STATE/unlocked"
    exec sh -c "$(printf '%s' "$last" | sed 's/^git-/git /')"
  fi
  i=$((i+1))
done
echo "git@$host: Permission denied (publickey)." >&2
exit 255
'''


def prepare():
    """The stand-in ssh, its passphrase, and a remote reached through it (the sample's own bare remote)."""
    os.makedirs(STATE, exist_ok=True)
    for name in ('known', 'runs', 'slow', 'unlocked'):
        if os.path.exists(os.path.join(STATE, name)): os.remove(os.path.join(STATE, name))
    with open(os.path.join(STATE, 'passphrase'), 'w') as f: f.write(SECRET)
    ssh = os.path.join(STATE, 'fake-ssh')
    with open(ssh, 'w') as f: f.write(SCRIPT.replace('@STATE@', STATE))
    os.chmod(ssh, 0o755)
    for repository in (PL, OTHER):
        g(repository, 'remote', 'add', REMOTE, 'kaern-check.invalid:' + os.path.join(SAMPLES, 'remotes', 'powerlens.git'))
        g(repository, 'config', 'core.sshCommand', ssh)
        g(repository, 'config', 'ssh.variant', 'simple')


def ask(d): return d['askpass']
def runs():
    path = os.path.join(STATE, 'runs')
    return len(open(path).read().split()) if os.path.exists(path) else 0
def fetched(): return git('rev-parse', '--verify', '-q', 'refs/remotes/%s/develop' % REMOTE) != ''
def unlocked():
    path = os.path.join(STATE, 'unlocked')
    return len(open(path).read().split()) if os.path.exists(path) else 0


launch_prepared(mode, prepare=prepare)
show_tab('powerlens')
settle(label='powerlens')
assert not fetched()

# Fetch: a host ssh hasn't seen. The window says which and shows its key; Connect.
k('fetch')
d = until(lambda d: ask(d).get('kind') == 'newHost' and ask(d)['window'], label='the new host question')
print('asked:', ask(d)['question'], '·', ask(d)['action'])
assert ask(d)['action'] == 'Fetch' and 'kaern-check.invalid' in ask(d)['question'], ask(d)
snap('ssh-newhost', window='SSH')
k('askpassAnswer')

# Its key's passphrase: a wrong one is asked again, the right one remembered.
d = until(lambda d: ask(d).get('kind') == 'passphrase' and not ask(d)['retry'], label='the passphrase question')
snap('ssh-passphrase', window='SSH')
k('askpassAnswer', 'not it')
until(lambda d: ask(d).get('kind') == 'passphrase' and ask(d)['retry'], label='asked again after a wrong one')
snap('ssh-passphrase-again', window='SSH')
k('askpassRemember', 'on')
k('askpassAnswer', SECRET)
d = settle(lambda d: fetched() and ask(d)['waiting'] == 0 and not ask(d)['window'], seconds=60, label='fetched through ssh')
assert ask(d)['saved'] == [KEY], ask(d)['saved']
assert d['active']['alert'] == '', d['active']['alert']
shown = ask(d)['shown']
print('connected, unlocked, remembered:', ask(d)['saved'])

# Fetch again: the saved passphrase answers; no window.
before = runs()
k('fetch')
d = settle(lambda d: runs() > before and d['active']['activity'] == '', seconds=60, label='the second fetch')
assert ask(d)['shown'] == shown and d['active']['alert'] == '', (ask(d), d['active']['alert'])
print('fetched again without a question')

# The key's passphrase was changed, the saved one no longer fits, and two tabs fetch at once: each ssh is given the
# saved one, each is turned down, and Kaern asks, once. The answer serves both.
with open(os.path.join(STATE, 'passphrase'), 'w') as f: f.write(NEW_SECRET)
with open(os.path.join(STATE, 'slow'), 'w') as f: f.write('1.5')
shown, before = ask(d)['shown'], unlocked()
# The second fetch starts while the first ssh still holds its first answer (no waiting for the tab in between).
k('fetch')
k('activateName', OTHER_TAB)
k('fetch')
d = until(lambda d: ask(d).get('kind') == 'passphrase' and ask(d)['retry'], seconds=60, label='asked: the saved passphrase was turned down')
k('askpassAnswer', NEW_SECRET)
d = settle(lambda d: unlocked() == before + 2 and ask(d)['waiting'] == 0 and not ask(d)['window'] and d['active']['activity'] == '',
           seconds=90, label='both fetches through')
assert ask(d)['shown'] == shown + 1, 'one question for the two: %d' % (ask(d)['shown'] - shown)
assert d['active']['alert'] == '', d['active']['alert']
os.remove(os.path.join(STATE, 'slow'))
show_tab('powerlens')
d = settle(lambda d: d['active']['activity'] == '', label='powerlens again')
assert d['active']['alert'] == '' and d['active']['phase4']['fetchProblem'] == '', (d['active']['alert'], d['active']['phase4']['fetchProblem'])
print('two fetches at once with an outdated saved passphrase: asked once, both through')

# Cancel: the fetch ends, with no alert and no problem noted.
k('askpassForget')
k('fetch')
until(lambda d: ask(d).get('kind') == 'passphrase', label='asked once more')
k('askpassCancel')
d = settle(lambda d: ask(d)['waiting'] == 0 and d['active']['activity'] == '', label='the fetch ended')
assert d['active']['alert'] == '' and d['active']['phase4']['fetchProblem'] == '', (d['active']['alert'], d['active']['phase4']['fetchProblem'])
print('cancelled: no alert')

# Auto-fetch: no window; the locked key fails it, and auto-fetch pauses.
shown = ask(d)['shown']
k('autoFetchNow')
d = settle(lambda d: d['active']['phase4']['fetchProblem'] != '', seconds=60, label='auto-fetch failing')
assert ask(d)['shown'] == shown, 'auto-fetch showed the window'
assert d['active']['phase4']['fetchProblem'].startswith('sshKeyLocked'), d['active']['phase4']['fetchProblem']
assert d['active']['phase4']['autoFetchPaused'], 'auto-fetch paused'
print('auto-fetch:', d['active']['phase4']['fetchProblem'])
quit_app()
print('SSH PROMPTS OK')
