"""t_pullaround.py [light|dark] — a pull request on this Mac: checking it out, its branch, and where the app shows it (github.py
answers for GitHub, and a stand-in for ssh leads to the sample's remote).

One from a fork gets a branch of its own that follows the pull request, without a remote for the fork; one of the repository's a
branch that tracks it. Uncommitted changes go into a stash first, and ⌘Z takes all of it back. A branch that's here already is
switched to and brought up to date. The checked-out branch's is in the toolbar, every branch's on its row in the sidebar and its
label in the graph; a merged one says that its branch can go. One with conflicts names the files, and the base branch is merged
into it here."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
made = {}
SETTINGS = 'Sources/PowerLens/Settings/SettingsView.swift'


def head(): return git('rev-parse', '--abbrev-ref', 'HEAD')
def stand(d): return shown(d)['stand']
def follow(branch, ref): git('config', 'branch.%s.remote' % branch, 'origin'); git('config', 'branch.%s.merge' % branch, ref)
def done(label, check=lambda d: True): return settle(lambda d: d['active']['activity'] == '' and check(d), label=label)


def around():
    made.update(board_page(hub))
    # #14: a branch of the repository itself, not here yet.
    b = Branch()
    made['notify'] = b.commit('feat: charge limit notifications', {'Sources/PowerLens/Notify.swift': 'struct Notify {}\n'}, 'minji-park', 100)
    b.push('refs/heads/feature/charge-limit-notify')
    hub.pages[14] = page(body='Tells you when the limit is reached.', head=made['notify'], base=g(b.root, 'rev-parse', 'HEAD~1'), files=changed(b.root, 'HEAD~1', 'HEAD'),
                         timeline=[commit(made['notify'], 'feat: charge limit notifications', 'minji-park', 100)])
    # #10 was merged, and its branch is still here as it was then.
    follow('feature/charge-limit-awareness', 'refs/heads/feature/charge-limit-awareness')
    made['awareness'] = git('rev-parse', 'feature/charge-limit-awareness')
    hub.pages[10] = page(head=made['awareness'], base=git('rev-parse', 'develop'), merged_as=g(PL, 'log', '-1', '--format=%H', '--grep=pull request #10', 'develop'), merged_by='minji-park')
    # #11 and develop changed the same line since.
    base = Branch()
    start = base.commit('feat: a settings window', {SETTINGS: 'struct SettingsView {\n    let title = "Settings"\n}\n'}, 'minji-park', 3000)
    base.push('refs/heads/develop')
    theirs = base.commit('feat: reorganize settings navigation', {SETTINGS: 'struct SettingsView {\n    let title = "PowerLens Settings"\n}\n'}, 'minji-park', 2000)
    base.push('refs/heads/feature/reliability-and-release')
    base.go(start)
    made['develop'] = base.commit('feat: name the window', {SETTINGS: 'struct SettingsView {\n    let title = "Preferences"\n}\n'}, 'sungho-lee', 1000)
    base.push('refs/heads/develop')
    git('branch', '-D', 'feature/reliability-and-release')
    hub.pages[11] = page(head=theirs, base=made['develop'], files=changed(base.root, start, theirs), mergeable='CONFLICTING', status='DIRTY',
                         timeline=[commit(theirs, 'feat: reorganize settings navigation', 'minji-park', 2000)])
    hub.pages[13] = page(body='Alpha builds stopped.', head=git('rev-parse', 'origin/feature/restore-automatic-alpha'), base=git('rev-parse', 'develop'),
                         checks=[check('build'), check('test', conclusion='FAILURE', run=77)])


launch_prepared(mode, prepare=on_ssh(then=around), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978')
    d = settle(lambda d: pulls(d)['stage'] == 'ready' and len(pulls(d)['byBranch']) == 2, label='whose the branches are')

    # --- Whose branch is it? An open one by its branch, a merged one that GitHub was asked about by the names of branches that were pushed.
    assert pulls(d)['byBranch'] == {'feature/restore-automatic-alpha': '13 failing', 'feature/charge-limit-awareness': '10 merged'}, pulls(d)['byBranch']
    asked_for = [v for n, v in hub.asked if n == 'BranchPullRequests']
    assert len(asked_for) == 1 and [v for key, v in asked_for[0].items() if key[0] == 'b'] == ['feature/charge-limit-awareness'], asked_for
    assert pulls(d)['current'] == 13 and 'toolbarPull' in d['driver']['frames'], 'the toolbar has the checked-out branch’s'
    # A branch that follows another repository's of the same owner isn't #14's, whatever its name. One that follows #14's is.
    git('remote', 'add', 'other', 'https://github.com/progresshans/other-lens.git')
    for name in ('elsewhere', 'notify-here'): git('branch', '--no-track', name, 'develop'); follow(name, 'refs/heads/feature/charge-limit-notify')
    git('config', 'branch.elsewhere.remote', 'other'); git('update-ref', 'refs/remotes/other/feature/charge-limit-notify', 'develop')
    d = settle(lambda d: 'notify-here' in pulls(d)['byBranch'] and 'elsewhere' in pulls(d)['newPages'], label='the branch that is #14’s')
    assert pulls(d)['byBranch']['notify-here'].startswith('14 ') and 'elsewhere' not in pulls(d)['byBranch'], pulls(d)['byBranch']
    # A new pull request starts in the repository that has the branch, also when that isn't the default remote's.
    starts = lambda repository, branch: 'https://github.com/progresshans/%s/compare/%s?expand=1' % (repository, branch)
    assert pulls(d)['newPages']['elsewhere'] == starts('other-lens', 'feature/charge-limit-notify'), pulls(d)['newPages']
    assert pulls(d)['newPages']['feature/restore-automatic-alpha'] == starts('powerlens', 'feature/restore-automatic-alpha'), pulls(d)['newPages']
    # Many forks have a branch with that name, and the newest pull requests from one aren't yours: it's found by whose branch it is.
    # The same for one of the repository itself. Of several from the same branch it's the one that was merged with what's here.
    tip, board_ = git('rev-parse', 'develop'), hub.pulls
    hub.pulls = board_ + [pull(n, 'docs: a typo', who, 'patch-1', fork=who != 'progresshans', state='MERGED', opened=90000 - n, updated=80000 - n)
                          for n, who in ((3, 'progresshans'), (4, 'sungho-lee'), (5, 'minji-park'), (6, 'sungho-lee'), (7, 'yuna-seo'))]
    for n in (3, 4): hub.pages[n] = page(head=tip)
    for name, remote in (('typo', 'https://github.com/sungho-lee/powerlens.git'), ('typo-here', 'origin')):
        git('branch', '--no-track', name, 'develop'); git('config', 'branch.%s.remote' % name, remote); git('config', 'branch.%s.merge' % name, 'refs/heads/patch-1')
    d = settle(lambda d: {'typo', 'typo-here'} <= set(pulls(d)['byBranch']), label='two branches with a common name')
    assert (pulls(d)['byBranch']['typo'], pulls(d)['byBranch']['typo-here']) == ('4 merged', '3 merged'), pulls(d)['byBranch']
    git('branch', '-D', 'typo', 'typo-here'); hub.pulls = board_
    git('branch', '-D', 'elsewhere', 'notify-here'); git('remote', 'remove', 'other')
    d = settle(lambda d: len(pulls(d)['byBranch']) == 2 and len(pulls(d)['sources']) == 1, label='as it was')
    snap('pullaround-graph', mode)
    k('pulls', 'card', 'toolbar')
    settle(lambda d: hub.count('PullRequestDetails') == 1, label='its checks')
    time.sleep(.4)
    snap('pullaround-toolbar', mode, composite=True, changed=True)
    # (The card last: when the appearance changes the graph makes its labels again, and a card that was up stays until a click.)
    k('pulls', 'card', 'off'); k('pulls', 'card', '13')
    until(lambda d: True); time.sleep(.6)
    snap('pullaround-card', mode, composite=True, changed=True)
    k('pulls', 'card', 'off')
    settle()
    # A click on its mark in the graph opens it.
    x, y, w, h = settle(lambda d: 'labelPull 13' in d['driver']['frames'])['driver']['frames']['labelPull 13']
    k('click', x + w / 2, y + h / 2)
    d = settle(lambda d: shown(d) and shown(d)['number'] == 13, label='opened from its label')
    assert shown(d)['isCheckedOut'] and stand(d)[:2] == ['Draft', '2 commits aren’t pushed yet'], stand(d)
    k('pulls', 'leave')

    # --- The branch menu names it; a branch without one can get one.
    ITEMS = os.path.join(RUN_DIR, 'items.json')
    def items(*what):
        if os.path.exists(ITEMS): os.remove(ITEMS)
        k('menuItems', ITEMS, *what); sync()
        return {i['title']: i for i in json.load(open(ITEMS)) if i.get('title')}
    mine = items('branch', 'feature/restore-automatic-alpha')
    assert mine['Show Pull Request #13']['hint'] == '1 failing check' and 'Create Pull Request…' not in mine, list(mine)
    assert 'Create Pull Request…' in items('branch', 'develop')
    assert items('pull', '15')['Check Out…']['enabled'] and not items('pull', '13')['Switch to Its Branch…']['enabled']

    # --- One from a fork: a branch that follows the pull request, no remote; the 13 changes go into a stash. ⌘Z takes it back.
    before, changes = head(), git('status', '--porcelain')
    d = open_page(15)
    assert shown(d)['branchName'] == 'pr/15-shortfall-markers' and shown(d)['localBranch'] == ''
    k('pulls', 'checkout', 'on')
    settle(lambda d: shown(d)['checkingOut'], label='the popover')
    time.sleep(.5)
    snap('pullaround-checkout', mode, composite=True, changed=True)
    k('pulls', 'checkout', 'off')
    # Another program has git's configuration locked just then, so the new branch can't follow anything: you're where you were.
    lock = os.path.join(PL, '.git', 'config.lock'); open(lock, 'w').close()
    k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash')
    d = done('the configuration is locked', lambda d: d['active']['alert'])
    os.remove(lock); k('dismiss')
    def as_before(): return head() == before and 'pr/15' not in git('branch') and git('status', '--porcelain') == changes and 'Before checking out' not in git('stash', 'list')
    assert as_before(), (head(), git('branch'), d['active']['alert'])
    # The repository's own hook runs once git has switched, and git ends with its status. One that fails (git-lfs isn't there, for
    # one), or is stopped because it takes too long, changes nothing about it: all of it is done, and taken back.
    def all_there(): return head() == 'pr/15-shortfall-markers' and git('config', 'branch.pr/15-shortfall-markers.merge') == 'refs/pull/15/head' and git('status', '--porcelain') == '' and 'Before checking out #15' in git('stash', 'list')
    def on_it(what):
        d = done(what, lambda d: shown(d)['isCheckedOut'] or d['active']['alert'])
        assert all_there() and not d['active']['alert'], (what, head(), git('stash', 'list'), d['active']['alert'])
    def off_it(what):
        d = done(what, lambda d: d['active']['branch'] == before or d['active']['alert'])
        assert as_before() and not d['active']['alert'], (what, head(), git('branch'), git('stash', 'list'), d['active']['alert'])
    hook, slow = os.path.join(PL, '.git', 'hooks', 'post-checkout'), os.path.join(RUN_DIR, 'slow-hook')
    os.makedirs(os.path.dirname(hook), exist_ok=True)
    with open(hook, 'w') as f: f.write('#!/bin/sh\necho "git-lfs was not found" >&2\n[ -e "%s" ] && rm "%s" && sleep 20\nexit 2\n' % (slow, slow))
    os.chmod(hook, 0o755)
    def stopped():
        until(lambda d: not os.path.exists(slow), label='the hook'); k('stopCommand', 'switch')
    k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash'); on_it('checked out in spite of the hook')
    k('undo'); off_it('taken back in spite of it')
    open(slow, 'w').close(); k('redo'); stopped(); on_it('again, with the hook stopped')
    open(slow, 'w').close(); k('undo'); stopped(); off_it('taken back, with the hook stopped')
    open(slow, 'w').close(); k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash'); stopped(); on_it('checked out, with the hook stopped')
    k('undo'); off_it('back at the start'); os.remove(hook)
    k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash')
    d = done('checked out', lambda d: shown(d)['isCheckedOut'])
    assert head() == 'pr/15-shortfall-markers' and git('rev-parse', 'HEAD') == made['head'] and git('remote') == 'origin'
    assert git('config', 'branch.pr/15-shortfall-markers.merge') == 'refs/pull/15/head' and git('status', '--porcelain') == ''
    assert d['active']['toast']['message'] == 'Checked out #15 as pr/15-shortfall-markers · your 13 changes are in a stash', d['active']['toast']
    assert pulls(d)['current'] == 15 and pulls(d)['byBranch']['pr/15-shortfall-markers'].startswith('15 '), pulls(d)['byBranch']
    snap('pullaround-here', mode)
    k('undo')
    d = done('taken back', lambda d: not shown(d)['isCheckedOut'])
    assert as_before()
    k('redo')
    d = done('and again', lambda d: shown(d)['isCheckedOut'])
    assert git('config', 'branch.pr/15-shortfall-markers.merge') == 'refs/pull/15/head' and git('status', '--porcelain') == ''

    # Something new is in the way of what's in the stash: nothing is taken back, and the stash is still there.
    stashed = next(name for name in git('stash', 'show', '--name-only').split('\n') if os.path.exists(os.path.join(PL, name)))
    old = open(os.path.join(PL, stashed)).read()
    open(os.path.join(PL, stashed), 'w').write('// new\n' + old)
    settle(lambda d: git('status', '--porcelain') and d['phase6']['changeCount'] == 1, label='a new change')
    k('undo')
    d = done('what is in the way', lambda d: d['active']['alert'])
    assert head() == 'pr/15-shortfall-markers' and 'Before checking out #15' in git('stash', 'list') and open(os.path.join(PL, stashed)).read().startswith('// new'), (head(), d['active']['alert'])
    assert os.path.basename(stashed) + ' changed since' in d['active']['alert'], d['active']['alert']
    k('dismiss'); open(os.path.join(PL, stashed), 'w').write(old)
    settle(lambda d: d['phase6']['changeCount'] == 0, label='without it')

    # The same when the branch before has another commit by now.
    git('switch', '-q', before); open(os.path.join(PL, stashed), 'a').write('// one more\n')
    settle(lambda d: d['active']['branch'] == before and d['phase6']['changeCount'] == 1, label='another change where it began')
    k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash'); done('checked out once more', lambda d: shown(d)['isCheckedOut'])
    before_tip = git('rev-parse', before); git('update-ref', 'refs/heads/' + before, before_tip + '~1')
    k('undo'); d = done('it moved', lambda d: d['active']['alert'])
    assert head() == 'pr/15-shortfall-markers' and before + ' moved since' in d['active']['alert'] and git('stash', 'list').count('Before checking out #15') == 2 and git('status', '--porcelain') == '', d['active']['alert']
    k('dismiss'); git('update-ref', 'refs/heads/' + before, before_tip); git('stash', 'drop', '-q')
    # And with something staged that's nowhere else (its file is as it was committed): it stays staged.
    git('switch', '-q', before); open(os.path.join(PL, stashed), 'a').write('// staged\n'); git('add', stashed)
    settle(lambda d: d['active']['branch'] == before and d['phase6']['changeCount'] == 1, label='a staged change where it began')
    k('pulls', 'checkOut', 'pr/15-shortfall-markers', 'stash'); done('checked out with it', lambda d: shown(d)['isCheckedOut'])
    other = next(n for n in git('ls-files').split('\n') if n.endswith('.swift') and n != stashed); kept = open(os.path.join(PL, other)).read()
    open(os.path.join(PL, other), 'a').write('// only staged\n'); git('add', other); open(os.path.join(PL, other), 'w').write(kept)
    settle(lambda d: d['phase6']['changeCount'] >= 1, label='staged only')
    k('undo'); d = done('it is staged', lambda d: d['active']['alert'])
    assert head() == 'pr/15-shortfall-markers' and git('show', ':' + other).endswith('// only staged') and git('stash', 'list').count('Before checking out #15') == 2, (head(), d['active']['alert'])
    k('dismiss'); git('reset', '-q', '--hard'); git('stash', 'drop', '-q')
    settle(lambda d: d['phase6']['changeCount'] == 0, label='clean again')

    # Deleted and brought back, it follows it still.
    git('switch', '-q', 'develop')
    settle(lambda d: d['active']['branch'] == 'develop' and shown(d)['localBranch'] == 'pr/15-shortfall-markers', label='somewhere else')
    k('deleteBranch', 'pr/15-shortfall-markers')
    done('deleted', lambda d: shown(d)['localBranch'] == '')
    k('undo')
    d = done('brought back', lambda d: shown(d)['localBranch'] == 'pr/15-shortfall-markers')
    assert git('config', 'branch.pr/15-shortfall-markers.merge') == 'refs/pull/15/head' and git('config', 'branch.pr/15-shortfall-markers.remote') == 'origin'
    git('switch', '-q', 'pr/15-shortfall-markers')
    settle(lambda d: shown(d)['isCheckedOut'], label='and on it again')

    # What it follows is in the configuration only: the refs are the same when that changes (a remote that gets another name).
    for number, stands in ((14, '14 '), (15, '15 ')):
        git('config', 'branch.pr/15-shortfall-markers.merge', 'refs/pull/%d/head' % number)
        settle(lambda d: pulls(d)['byBranch'].get('pr/15-shortfall-markers', '').startswith(stands), label='it follows #%d' % number)

    # --- The pull request got a commit: Pull brings it, though there's no branch of a remote.
    b = Branch(made['head'])
    more = b.commit('test: one more case', {RECOVERY: RECOVERY_NEW + '// more\n'}, minutes=5)
    b.push('refs/pull/15/head')
    hub.pages[15]['head'] = more
    k('pull')
    done('pulled')
    assert git('rev-parse', 'HEAD') == more, 'the new commit is here'

    # --- One of the repository's own: the branch tracks it. Back to one that's here: switched to, and brought forward.
    d = open_page(14)
    k('pulls', 'checkOut', shown(d)['branchName'])
    d = done('checked out', lambda d: shown(d)['isCheckedOut'])
    assert head() == 'feature/charge-limit-notify' and git('rev-parse', '--abbrev-ref', '@{u}') == 'origin/feature/charge-limit-notify'
    git('reset', '-q', '--hard', 'HEAD~1')
    git('switch', '-q', 'develop')
    d = settle(lambda d: d['active']['branch'] == 'develop' and shown(d)['localBranch'] == 'feature/charge-limit-notify' and not shown(d)['isCheckedOut'], label='on develop')
    k('pulls', 'checkOut', 'feature/charge-limit-notify')
    d = done('switched', lambda d: shown(d)['isCheckedOut'])
    assert git('rev-parse', 'HEAD') == made['notify'] and d['active']['toast']['message'] == 'Switched to feature/charge-limit-notify and pulled 1 commit', d['active']['toast']
    # ⌘Z takes back both.
    k('undo'); done('taken back', lambda d: d['active']['branch'] == 'develop')
    assert git('rev-parse', 'feature/charge-limit-notify') == git('rev-parse', made['notify'] + '~1'), 'the commit it pulled is still on it'
    k('redo'); done('and again', lambda d: shown(d)['isCheckedOut'])
    assert git('rev-parse', 'HEAD') == made['notify']
    # A file of yours is in the way of its new commit: you're where you were.
    k('undo'); done('back once more', lambda d: d['active']['branch'] == 'develop')
    mine = os.path.join(PL, git('diff', '--name-only', '--diff-filter=A', made['notify'] + '~1', made['notify']))
    open(mine, 'w').write('// mine\n')
    k('pulls', 'checkOut', 'feature/charge-limit-notify')
    d = done('what is in the way', lambda d: d['active']['alert'])
    assert head() == 'develop' and open(mine).read() == '// mine\n' and git('rev-parse', 'feature/charge-limit-notify') != made['notify'], (head(), d['active']['alert'])
    k('dismiss'); os.remove(mine)
    k('pulls', 'checkOut', 'feature/charge-limit-notify')
    done('and there', lambda d: shown(d)['isCheckedOut'])

    # --- Merged: it can be found in the graph, and its branch can go.
    d = open_page(10)
    assert stand(d)[0] == 'Merged into develop' and stand(d)[1].endswith('your local branch can go') and shown(d)['localBranch'] == 'feature/charge-limit-awareness', stand(d)
    snap('pullaround-merged', mode)
    k('pulls', 'graph')
    d = settle(lambda d: hub.pages[10]['merged_as'][:7] in d['active']['selection'], label='the merge in the graph')
    k('deleteBranch', 'feature/charge-limit-awareness')
    d = done('deleted', lambda d: 'feature/charge-limit-awareness' not in pulls(d)['byBranch'])

    # --- Conflicts: which files, once its commits are here; the base branch is merged into it on this Mac.
    d = open_page(11)
    assert stand(d)[0] == 'Conflicts with develop' and stand(d)[2] == 'mergeBase', stand(d)
    k('pulls', 'side', 'changes')
    d = settle(lambda d: shown(d)['conflicts'], label='the files that conflict')
    assert shown(d)['conflicts'] == [SETTINGS] and stand(d)[1] == 'In SettingsView.swift', stand(d)
    k('pulls', 'mergeBase')
    d = settle(lambda d: d['active']['confirmation'], label='what will happen')
    assert head() == 'feature/charge-limit-notify'
    k('confirm')
    d = settle(lambda d: d['active']['operation'], seconds=40, label='merging')
    assert head() == 'feature/reliability-and-release' and git('diff', '--name-only', '--diff-filter=U') == SETTINGS, git('status', '--short')
    d = open_page(11)
    assert stand(d) == ['Merging develop on your Mac', 'Resolve SettingsView.swift, then commit and push', 'resolve'], stand(d)
    snap('pullaround-merging', mode, turning=True)
    print('OK t_pullaround', mode)
finally:
    quit_app()
