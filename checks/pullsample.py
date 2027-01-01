"""The pull requests the checks look at, on powerlens: what the stand-in GitHub (github.py) has, and the sample's remotes and
sign-in for it."""
import os, subprocess, time
from k5 import *
import github
from github import GitHub, ago, pull
from pullpages import check, comment, commit, event, file, page, review, text, thread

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


def on_server(hub):
    """prepare() for launch_prepared: powerlens' origin is on the stand-in's own git server, which wants a sign-in (signins.py).
    What says that its pull requests are on GitHub is another remote, which git leaves alone."""
    def prepare():
        root = os.path.join(SAMPLES, 'powerlens')
        hub.signins.folders[REPOSITORY] = g(root, 'remote', 'get-url', 'origin')
        g(root, 'remote', 'set-url', 'origin', '%s/%s.git' % (hub.address.removesuffix('/api/v3'), REPOSITORY))
        g(root, 'remote', 'add', 'upstream', 'https://github.com/%s.git' % REPOSITORY)
        g(root, 'config', 'remote.upstream.skipFetchAll', 'true')
        with open(GITCONFIG, 'a') as f: f.write('[http "https://github.com"]\n\tproxy = http://127.0.0.1:1\n')
    return prepare


def keep_token(token, login='progresshans', host='github.com'):
    """What a sign-in left in git's credential helper (a test session's is a file)."""
    with open(session()[:-len('.json')] + '.credentials', 'a') as f: f.write('https://%s:%s@%s\n' % (login, token, host))


def pulls(d): return d['pulls']
def numbers(d): return [r['n'] for r in pulls(d)['rows']]
def row(d, n): return next(r for r in pulls(d)['rows'] if r['n'] == n)
def frames(d): return d['phase5']['layout']['panes']['frames']


# ---------------------------------------------------------------------------------------------
# Their pages: commits that are on the sample's remote only, and what GitHub says about them.

TRACKER = 'Sources/PowerLens/Charging/ShortfallTracker.swift'
MARKER = 'Sources/PowerLens/MenuBar/ShortfallMarker.swift'
RECOVERY = 'Tests/PowerLensTests/ShortfallRecoveryTests.swift'

TRACKER_OLD = '''import Foundation

/// A stretch in which the adapter gives less than the Mac asks for.
///
/// Every sample below what is required leaves a marker for the menu bar. A marker is
/// confirmed once a second sample in a row falls short: a single one is often a fluke
/// of the adapter, which reports its power a moment late.
///
/// See docs/POWER.md for where the samples come from.

struct PowerSample {
    let date: Date
    let watts: Double
    let requiredWatts: Double
}

// MARK: - Tracking

final class ShortfallTracker {
    private(set) var markers: [ShortfallMarker] = []

    func record(_ sample: PowerSample) {
        if sample.watts >= sample.requiredWatts {
            markers.removeAll { $0.isConfirmed }
            return
        }
        markers.append(ShortfallMarker(at: sample.date, watts: sample.watts))
    }

    func reset() {
        markers.removeAll()
    }

    /// The worst of the shortfalls, for the menu bar's color.
    var worst: ShortfallMarker? {
        markers.min { $0.watts < $1.watts }
    }
}

// MARK: - State

extension ShortfallTracker {
    var hasActiveShortfall: Bool {
        markers.contains { !$0.isConfirmed }
    }
}
'''
TRACKER_NEW = TRACKER_OLD.replace('''    private(set) var markers: [ShortfallMarker] = []

    func record(_ sample: PowerSample) {
        if sample.watts >= sample.requiredWatts {
            markers.removeAll { $0.isConfirmed }
            return
        }
''', '''    private(set) var markers: [ShortfallMarker] = []
    /// Samples since the adapter came back, kept until the recovery is confirmed.
    private var recovering: [PowerSample] = []

    func record(_ sample: PowerSample) {
        guard sample.watts < sample.requiredWatts else {
            recovering.append(sample)
            if recovering.count >= Self.samplesToConfirmRecovery {
                markers.removeAll { $0.isConfirmed }
                recovering.removeAll()
            }
            return
        }
        recovering.removeAll()
''').replace('''extension ShortfallTracker {
    var hasActive''', '''extension ShortfallTracker {
    /// Two full samples in a row end a shortfall. One can be a fluke of the adapter.
    static let samplesToConfirmRecovery = 2

    var hasActive''')
MARKER_OLD = '''import Foundation

/// A sample that fell short of what the Mac asked for.
///
/// The menu bar draws one dot for each.
struct ShortfallMarker: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let watts: Double
    var isConfirmed: Bool { true }

    init(at date: Date, watts: Double) {
        self.date = date
        self.watts = watts
    }
}
'''
MARKER_NEW = MARKER_OLD.replace('''    var isConfirmed: Bool { true }
''', '''    /// Confirmed once a second sample in a row falls short.
    var isConfirmed: Bool { confirmations >= 2 }
    var confirmations = 1
''')
RECOVERY_NEW = '''import Testing
@testable import PowerLens

struct ShortfallRecoveryTests {
    @Test func keepsMarkersUntilTwoFullSamples() {
        let tracker = ShortfallTracker()
        tracker.record(.short(watts: 41, required: 60))
        tracker.record(.short(watts: 38, required: 60))
        tracker.record(.full(watts: 61, required: 60))
        #expect(tracker.markers.count == 2)
        tracker.record(.full(watts: 62, required: 60))
        #expect(tracker.markers.isEmpty)
    }
}
'''
WHO = {'progresshans': ('Han Hyeonjin', 'hanhyeonjin@kaern.invalid'), 'minji-park': ('Minji Park', 'minji.dev@kaern.invalid'),
       'sungho-lee': ('Sungho Lee', 'sungho@kaern.test')}


def bare(): return os.path.join(SAMPLES, 'remotes', 'powerlens.git')
def ssh_log(): return os.path.join(RUN_DIR, 'ssh.log')


def fetches():
    """What git asked the remote for, one line per connection."""
    return open(ssh_log()).read().splitlines() if os.path.exists(ssh_log()) else []


def on_ssh(token='ghp_check', then=None):
    """prepare() for launch_prepared: powerlens' origin is git@github.com, and a stand-in for ssh leads there to the sample's own
    remote, which hands out any commit it has, as GitHub does. `then()` goes on from there."""
    def prepare():
        script = os.path.join(RUN_DIR, 'ssh-github')
        with open(script, 'w') as f:
            f.write('#!/bin/sh\n[ "$1" = "-G" ] && exit 1\necho "$2" >> "%s"\n[ -e "%s.down" ] && { echo "ssh: connect to host github.com port 22: Network is unreachable" >&2; exit 255; }\n'
                    'command=${2%%%% *}\nexec "%s" "${command#git-}" "%s"\n' % (ssh_log(), ssh_log(), GIT, bare()))
        os.chmod(script, 0o755)
        g(bare(), 'config', 'uploadpack.allowAnySHA1InWant', 'true')
        g(os.path.join(SAMPLES, 'powerlens'), 'remote', 'set-url', 'origin', 'git@github.com:%s.git' % REPOSITORY)
        with open(GITCONFIG, 'a') as f: f.write('[core]\n\tsshCommand = %s\n[ssh]\n\tvariant = simple\n' % script)
        if token: keep_token(token)
        if then: then()
    return prepare


def ssh_down(is_down=True):
    """The remote can't be reached (or can again)."""
    path = ssh_log() + '.down'
    if is_down: open(path, 'w').close()
    elif os.path.exists(path): os.remove(path)


class Branch:
    """Commits made in a clone of the sample's remote and pushed there under refs that aren't branches."""
    def __init__(self, start='develop'):
        self.root = os.path.join(SAMPLES, 'branch-%d' % len([n for n in os.listdir(SAMPLES) if n.startswith('branch-')]))
        g(SAMPLES, 'clone', '-q', '--no-tags', bare(), self.root)
        g(self.root, 'checkout', '-q', '--detach', start if len(start) == 40 else 'origin/' + start)

    def commit(self, message, files, who='sungho-lee', minutes=180):
        """`files`: path → text, or None to delete it. Returns the commit's id."""
        for path, text in files.items():
            whole = os.path.join(self.root, path)
            if text is None: os.remove(whole); continue
            os.makedirs(os.path.dirname(whole), exist_ok=True)
            with open(whole, 'wb' if isinstance(text, bytes) else 'w') as f: f.write(text)
        name, email = WHO[who]
        when = '@%d +0900' % (time.time() - minutes * 60)
        env = dict(ENV, GIT_AUTHOR_NAME=name, GIT_AUTHOR_EMAIL=email, GIT_COMMITTER_NAME=name, GIT_COMMITTER_EMAIL=email, GIT_AUTHOR_DATE=when, GIT_COMMITTER_DATE=when)
        subprocess.run([GIT, 'add', '-A'], cwd=self.root, env=env, check=True)
        subprocess.run([GIT, 'commit', '-q', '-m', message], cwd=self.root, env=env, check=True)
        return self.at()

    def at(self): return g(self.root, 'rev-parse', 'HEAD')
    def go(self, commit): g(self.root, 'checkout', '-q', commit)
    def push(self, ref, commit='HEAD'): g(self.root, 'push', '-q', '-f', 'origin', '%s:%s' % (commit, ref))


def hunk(root, old, new, path, until):
    """The piece of the diff GitHub keeps with a comment: its hunk, down to the line `until` of the new file."""
    lines = g(root, 'diff', '-U3', old, new, '--', path).split('\n')
    pieces, number = [], 0
    for line in lines:
        if line.startswith('@@'):
            pieces, number = [line], int(line.split('+')[1].split(',')[0].split(' ')[0]) - 1
            continue
        if not pieces: continue
        if not line.startswith('-'): number += 1
        pieces.append(line)
        if number == until and not line.startswith('-'): return '\n'.join(pieces)
    raise ValueError('line %d is not in the diff of %s' % (until, path))


def changed(root, old, new):
    """The files between two commits as GitHub lists them."""
    kinds = {'A': 'ADDED', 'D': 'DELETED', 'M': 'MODIFIED', 'R': 'RENAMED'}
    status = [line.split('\t') for line in g(root, 'diff', '-M', '--name-status', old, new).split('\n') if line]
    counts = [line.split('\t') for line in g(root, 'diff', '-M', '--numstat', old, new).split('\n') if line]
    return [file(s[-1], int(c[0].replace('-', '0')), int(c[1].replace('-', '0')), kinds[s[0][0]]) for s, c in zip(status, counts)]


def board_page(hub):
    """The page of #15, with its commits on the remote. Returns the commits: base, first, head and the base
    branch's own one after it."""
    branch = Branch()
    base = branch.commit('feat: track power shortfalls', {TRACKER: TRACKER_OLD, MARKER: MARKER_OLD}, 'minji-park', 4000)
    first = branch.commit('fix: keep shortfall markers until two full samples', {TRACKER: TRACKER_NEW, MARKER: MARKER_NEW}, minutes=60)
    head = branch.commit('test: cover recovery with partial samples', {RECOVERY: RECOVERY_NEW}, minutes=59)
    branch.push('refs/pull/15/head')
    # The base branch went on since: what is only there isn't part of the pull request.
    branch.go(base)
    tip = branch.commit('docs: where the samples come from', {'docs/POWER.md': '# Power\n'}, 'minji-park', 30)
    branch.push('refs/heads/shortfalls')
    tracker = next(i for i, line in enumerate(TRACKER_NEW.split('\n'), 1) if 'recovering.append' in line)
    constant = next(i for i, line in enumerate(TRACKER_NEW.split('\n'), 1) if 'static let samples' in line)
    says = lambda author, body, at: text(author, body, at, 'PRRC')
    first_review = review('minji-park', 'COMMENTED', '', 120)
    begun = first_review[1]['id']
    old = first[:7]
    hub.pages[15] = page(
        body='Recovery cleared confirmed shortfall markers as soon as one full sample arrived, so a flaky adapter made them flicker in the menu bar.\n\n'
             '## What changed\n- Markers stay until two full samples in a row confirm the recovery.\n'
             '- `ShortfallTracker` counts full samples; the menu bar code is the same as before.\n\n'
             '## How I tested\n- [x] Unit tests for the new count\n- [x] The 61 W adapter that drops to 38 W under load: the marker stays through the dip and clears a few seconds after\n'
             '- [ ] A hub that reports no voltage (I don’t have one at hand)',
        head=head, base=tip,
        timeline=[
            event('ReviewRequestedEvent', 'sungho-lee', 180, requestedReviewer='progresshans'), event('ReviewRequestedEvent', 'sungho-lee', 180, requestedReviewer='minji-park'),
            first_review, event('HeadRefForcePushedEvent', 'sungho-lee', 60, beforeCommit='5c1f0a8' + '0' * 33, afterCommit=first),
            commit(first, 'fix: keep shortfall markers until two full samples', 'sungho-lee', 60), commit(head, 'test: cover recovery with partial samples', 'sungho-lee', 59),
            review('minji-park', 'APPROVED', 'Looks good. The new test reads well.', 50),
            comment('sungho-lee', '@progresshans only the tracker changed; the menu bar code is the same as before. Happy to move the test into its own pull request if you’d rather.', 40),
        ],
        threads=[
            thread(TRACKER, tracker, [says('minji-park', 'A short sample in between starts the count over, so full, short, full keeps the markers. Is that on purpose?', 120),
                                      says('sungho-lee', 'Yes. Only two full samples in a row end a shortfall; one can be a fluke of the adapter. I’ll add full, short, full to the tests.', 40)],
                   review=begun, hunk=hunk(branch.root, base, head, TRACKER, tracker)),
            thread(TRACKER, constant, [says('minji-park', 'nit: should `samplesToConfirmRecovery` be a setting?', 120), says('sungho-lee', 'I’d keep it a constant until someone asks for one.', 60)],
                   review=begun, hunk=hunk(branch.root, base, head, TRACKER, constant), resolved='sungho-lee'),
            thread(MARKER, 10, [says('minji-park', 'nit: `confirmations >= 2` would read the way the description puts it: two samples in a row.', 120),
                                says('sungho-lee', 'Changed it in the force-push and added a doc comment above it.', 60)], review=begun, outdated=True,
                   hunk='@@ -7,7 +7,7 @@ struct ShortfallMarker: Identifiable, Equatable {\n     let id = UUID()\n     let date: Date\n     let watts: Double\n'
                        '-    var isConfirmed: Bool { true }\n+    var isConfirmed: Bool { confirmations > 1 }'),
        ],
        files=changed(branch.root, base, head),
        checks=[check('build · macOS 15', took=192, started=57), check('test', took=160, started=57), check('lint', took=18, started=57),
                check('notarize (dry run)', took=65, started=54)],
        labels=[('bug', 'd73a4a', 'Something isn’t working')], suggested=[('minji-park', False, True)])
    return dict(base=base, first=first, head=head, tip=tip, tracker=tracker, constant=constant, root=branch.root)


def shown(d): return d['pulls']['page']
def opened(d): return d['driver']['opened']
def asked(hub, since=0): return sorted(name for name, _ in hub.asked[since:])


PAGE_QUERIES = ['PullRequestDetails', 'PullRequestThreads', 'PullRequestTimeline']


def open_page(number, label='the page'):
    """Opens a pull request and waits until all of its page was read."""
    k('pulls', 'open', number)
    return settle(lambda d: shown(d) and shown(d)['number'] == int(number) and shown(d)['has'] and not shown(d)['partial'], label=label)
