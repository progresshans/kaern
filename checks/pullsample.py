"""The pull requests the checks look at, on powerlens: what the stand-in GitHub (github.py) has, and the sample's remotes and
sign-in for it."""
import os
from k5 import *
import github
from github import GitHub, ago, pull

REPOSITORY = 'progresshans/powerlens'


def board():
    """A board of pull requests: one that waits on you, one approved, one whose checks run, a failing draft of
    yours, one with changes asked for, and three that are over."""
    return [
        pull(16, 'build(deps): bump sparkle-project/Sparkle from 2.6.4 to 2.7.1', 'dependabot', 'dependabot/swift/sparkle-2.7.1',
             checks={'SUCCESS': 4}, reviews=['minji-park APPROVED'], opened=130, updated=121),
        pull(15, 'fix: keep shortfall markers after recovery', 'sungho-lee', 'fix/shortfall-markers', fork=True, checks={'SUCCESS': 4},
             asked=['progresshans'], reviews=['minji-park APPROVED'], opened=185, updated=40),
        pull(14, 'feat: charge limit notifications', 'minji-park', 'feature/charge-limit-notify', checks={'SUCCESS': 2, 'IN_PROGRESS': 2},
             reviews=['progresshans APPROVED', 'sungho-lee APPROVED'], opened=1500, updated=125),
        pull(13, 'fix: restore automatic alpha releases', 'progresshans', 'feature/restore-automatic-alpha', draft=True,
             checks={'SUCCESS': 3, 'FAILURE': 1}, opened=310, updated=185),
        pull(11, 'feat: reorganize settings navigation', 'minji-park', 'feature/reliability-and-release', checks={'SUCCESS': 4},
             reviews=['progresshans CHANGES_REQUESTED', 'sungho-lee COMMENTED'], opened=2900, updated=1500),
        pull(12, 'build: add an Intel slice', 'sungho-lee', 'feature/intel-builds', state='CLOSED', checks={'FAILURE': 1, 'SUCCESS': 3},
             opened=90000, updated=80000),
        pull(10, 'fix: charge limit sensor edge cases', 'minji-park', 'feature/charge-limit-awareness', state='MERGED', checks={'SUCCESS': 4},
             reviews=['progresshans APPROVED'], opened=92000, updated=81500),
        pull(9, 'fix: preserve confirmed shortfalls through recovery', 'sungho-lee', 'fix/power-provenance', state='MERGED', checks={'SUCCESS': 4},
             reviews=['progresshans APPROVED'], opened=95000, updated=84000),
    ]


def on_github(*remotes, token=None):
    """prepare() for launch_prepared: powerlens' origin is on GitHub (its pushes still go to the sample's own remote), with more
    `remotes` (name, address), and `token` is in git's credentials for progresshans. git itself reaches no server: its proxy is
    a port nobody listens on."""
    def prepare():
        root = os.path.join(SAMPLES, 'powerlens')
        local = g(root, 'remote', 'get-url', 'origin')
        g(root, 'remote', 'set-url', 'origin', 'https://github.com/%s.git' % REPOSITORY)
        g(root, 'remote', 'set-url', '--push', 'origin', local)
        for name, address in remotes: g(root, 'remote', 'add', name, address)
        with open(GITCONFIG, 'a') as f: f.write('[http]\n\tproxy = http://127.0.0.1:1\n')
        if token: keep_token(token)
    return prepare


def keep_token(token, login='progresshans', host='github.com'):
    """What a sign-in left in git's credential helper (a test session's is a file)."""
    with open(session()[:-len('.json')] + '.credentials', 'a') as f: f.write('https://%s:%s@%s\n' % (login, token, host))


def pulls(d): return d['pulls']
def numbers(d): return [r['n'] for r in pulls(d)['rows']]
def row(d, n): return next(r for r in pulls(d)['rows'] if r['n'] == n)
def frames(d): return d['phase5']['layout']['panes']['frames']
