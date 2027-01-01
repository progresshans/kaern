"""t_pullshallow.py [light|dark] — pull requests in a repository that has only a part of its history (git clone --depth), where git
can't tell which commit they begin at (github.py answers for GitHub, and a stand-in for ssh leads to the sample's remote).

GitHub is asked for it then, so the changes are the pull request's own and nothing the base branch did since. A commit that's
needed is fetched by itself, without the history before it. When GitHub can't be asked it says so, and shows no wrong changes."""
import os, subprocess, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board() + [pull(17, 'Combine notes', 'minji-park', 'feature/notes', base='release/notes')]
MERGED = os.path.join(SAMPLES, 'made', 'shallow-merge')
made = {}
SHALLOW, GUIDE = os.path.join(SAMPLES, 'made', 'powerlens-shallow'), 'docs/GUIDE.md'


def guide(*new): return ''.join('line %d%s\n' % (i, ' is new' if i in new else '') for i in range(1, 41))
def commits(): return g(SHALLOW, 'cat-file', '--batch-all-objects', '--batch-check=%(objecttype)').split('\n').count('commit')
def ready(d): return shown(d)['changes'] == 'ready' and not shown(d)['reading']


def prepare():
    """#15 from a fork as ever, and #14 on a branch of the repository: the clone has only the last commit of that one, too."""
    made.update(board_page(hub))
    branch = Branch()
    begins = branch.commit('docs: a guide', {GUIDE: guide()}, 'minji-park', 300)
    first = branch.commit('docs: a new line', {GUIDE: guide(20)}, 'minji-park', 90)
    last = branch.commit('docs: and a file', {'docs/MORE.md': 'more\n'}, 'minji-park', 80)
    branch.push('refs/heads/feature/guide')
    branch.go(begins)
    # The base branch has a commit the pull request doesn't.
    base = branch.commit('docs: something else', {'docs/ELSE.md': 'else\n'}, 'sungho-lee', 60)
    branch.push('refs/heads/release/guide')
    hub.pages[14] = page(head=last, base=base, files=changed(branch.root, begins, last),
                         timeline=[commit(first, 'docs: a new line', 'minji-park', 90), commit(last, 'docs: and a file', 'minji-park', 80)])
    made.update(begins=begins, first=first, last=last)
    g(SAMPLES, 'clone', '-q', '--depth', '1', '--no-single-branch', '--no-tags', 'file://' + bare(), SHALLOW)
    g(SHALLOW, 'remote', 'set-url', 'origin', 'git@github.com:%s.git' % REPOSITORY)

    # Both tips share "shared". At depth three, one parent of the merge still leads to
    # "older", but the other stops just short of "shared". git finds a plausible wrong base.
    b = Branch()
    older = b.at()
    shared = b.commit('already in the base', {'docs/BASE-ONLY.md': 'shared\n'})
    target = b.commit('advance the base', {'docs/TARGET.md': 'target\n'})
    b.push('refs/heads/release/notes')
    b.go(shared)
    b.commit('one', {'docs/ONE.md': 'one\n'})
    side = b.commit('two', {'docs/TWO.md': 'two\n'})
    b.go(older)
    b.commit('feature', {'docs/FEATURE.md': 'feature\n'})
    subprocess.run([GIT, '-c', 'user.name=Kaern Tests', '-c', 'user.email=test@kaern.invalid', 'merge', '--no-ff', '-q', '-m', 'combine notes', side],
                   cwd=b.root, env=ENV, check=True)
    tip = b.at()
    b.push('refs/heads/feature/notes')
    hub.pages[17] = page(head=tip, base=target, files=changed(b.root, shared, tip))
    g(SAMPLES, 'clone', '-q', '--depth', '3', '--no-single-branch', '--no-tags', 'file://' + bare(), MERGED)
    g(MERGED, 'remote', 'set-url', 'origin', 'git@github.com:%s.git' % REPOSITORY)
    assert g(bare(), 'merge-base', target, tip) == shared
    assert g(MERGED, 'merge-base', target, tip) == older != shared


hub.compare = lambda base, head: g(bare(), 'merge-base', base, head)
launch_prepared(mode, prepare=on_ssh(then=prepare), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    k('open', SHALLOW)
    settle(lambda d: d['active'].get('name') == 'powerlens-shallow' and d['phase5']['history']['shallow'], label='the shallow clone')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='the list')
    before = commits()

    # --- Neither the commit it begins at nor its first one is here. (Without its answer there are no changes: not wrong ones.)
    hub.troubles['compare'] = (502, {}, {'message': 'Server Error'})
    open_page(14); k('pulls', 'side', 'changes')
    d = settle(lambda d: shown(d)['changes'] not in ('none',) and not shown(d)['changes'].startswith('loading'), label='without the answer')
    print('   says:', shown(d)['changes'][:230], '|', shown(d)['changed'])
    assert shown(d)['changes'].startswith('failed') and 'part of its history' in shown(d)['changes'], (shown(d)['changes'], shown(d)['changed'])
    snap('pullshallow-failed', mode)
    hub.troubles.clear()
    k('pulls', 'side', 'conversation'); k('pulls', 'side', 'changes')
    d = settle(ready, label='the changes')
    assert sorted(shown(d)['changed']) == ['A docs/MORE.md +1 -0', 'M %s +1 -1' % GUIDE], shown(d)['changed']
    assert commits() == before + 1, 'only the commit it begins at was fetched: %d and %d' % (before, commits())

    # --- One commit by itself: against the one before it, which isn't here either.
    for id_, file_ in ((made['last'], 'A docs/MORE.md +1 -0'), (made['first'], 'M %s +1 -1' % GUIDE)):
        k('pulls', 'commit', id_)
        d = settle(lambda d: ready(d) and shown(d)['commit'] == id_, label='one commit')
        assert shown(d)['changed'] == [file_], shown(d)['changed']
    k('pulls', 'commit', 'all'); settle(lambda d: ready(d) and not shown(d)['commit'], label='all of them')

    # --- A comment on an old line goes where it was written: the base is the same as far as GitHub knows.
    k('pulls', 'write', 'old', 20, GUIDE); k('pulls', 'written', 'As it was'); k('pulls', 'send', 'single')
    d = settle(lambda d: not shown(d)['writing']['sending'] and not shown(d)['writing']['lines'], label='sent')
    said = [v['input'] for n, v in hub.asked if n == 'AddPullRequestReview'][-1]['threads'][0]
    assert (said['line'], said['side']) == (20, 'LEFT'), said

    # --- One from a fork. What the base branch did since (docs/POWER.md) isn't a part of it.
    open_page(15); k('pulls', 'side', 'changes')
    d = settle(ready, label='the changes of the one from a fork')
    assert sorted(c.split(' +')[0] for c in shown(d)['changed']) == sorted(['M ' + TRACKER, 'M ' + MARKER, 'A ' + RECOVERY]), shown(d)['changed']

    # A local merge base can also be wrong when it exists. If the comparison fails,
    # don't show the file already in the base. A retry can use a verified answer.
    k('open', MERGED)
    settle(lambda d: d['active'].get('name') == 'shallow-merge' and pulls(d)['stage'] == 'ready', label='merge with shallow ancestry')
    hub.troubles['compare'] = (502, {}, {'message': 'Server Error'})
    before = hub.count('compare')
    open_page(17); k('pulls', 'side', 'changes')
    d = settle(lambda d: shown(d)['changes'] != 'none' and not shown(d)['changes'].startswith('loading'), label='comparison unavailable')
    assert hub.count('compare') > before
    assert shown(d)['changes'].startswith('failed') and not shown(d)['changed'], shown(d)['changed']
    hub.troubles.clear()
    k('pulls', 'side', 'conversation'); k('pulls', 'side', 'changes')
    d = settle(ready, label='verified comparison')
    assert sorted(shown(d)['changed']) == ['A docs/FEATURE.md +1 -0', 'A docs/ONE.md +1 -0', 'A docs/TWO.md +1 -0']
finally:
    quit_app()
print('PULLSHALLOW OK')
