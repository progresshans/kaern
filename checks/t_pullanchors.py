"""Where comments on the old side go when only the base branch advances.

Use actual commits, the draft on disk and the request sent to the stand-in. The deleted line
is still visible as context at its old number, so a check for a valid line alone can't catch this.
"""
import json, os, sys, uuid
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *

mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
path = 'docs/ANCHOR.md'
words = 'Remove the tenth original line?'
made = {}


def prepare():
    b = Branch()
    lines = ['original line %d\n' % i for i in range(1, 22)]
    start = b.commit('before', {path: ''.join(lines)})
    first = b.commit('insert a line above', {path: 'new line\n' + ''.join(lines)})
    head = b.commit('remove line ten', {path: 'new line\n' + ''.join(lines[:9] + lines[10:])})
    b.go(start)
    other = b.commit('on the base alone', {path: 'independent\n' + ''.join(lines)})
    b.push('refs/heads/develop', start)
    b.push('refs/heads/independent', other)
    for n in range(21, 40):
        b.push('refs/pull/%d/head' % n, head)
        hub.pulls.append(pull(n, 'Anchor %d' % n, 'minji-park', 'topic/%d' % n))
        hub.pages[n] = page(head=head, base=start, files=changed(b.root, start, head))
    for tip, base, line in ((first, first, 11), (other, start, 10)):
        assert g(b.root, 'merge-base', tip, head) == base
        assert g(b.root, 'show', base + ':' + path).splitlines()[line - 1] == 'original line 10'
        assert '-%d ' % line in g(b.root, 'diff', '-U0', base, head, '--', path)
    made.update(branch=b, start=start, first=first, head=head, other=other)


def writing(d): return shown(d)['writing']


def draft_file(n): return session()[:-len('.json')] + '.drafts/github.com/%s/%d.json' % (REPOSITORY, n)


def saved(n):
    name = draft_file(n)
    if not os.path.exists(name): return []
    with open(name) as f: return json.load(f).get('lines', [])


def changes(stats):
    k('pulls', 'side', 'changes')
    return settle(lambda d: shown(d)['changes'] == 'ready' and stats in str(shown(d)['changed']), label='diff ' + stats)


def run(n, kind, when, moves=True):
    label = '#%d %s %s %s' % (n, kind, when, 'moved' if moves else 'unchanged')
    item = hub.pages[n]
    if kind == 'legacy':
        # A pre-upgrade draft without either the original merge base or the old branch tip.
        os.makedirs(os.path.dirname(draft_file(n)), exist_ok=True)
        with open(draft_file(n), 'w') as f:
            json.dump({'lines': [dict(id=str(uuid.uuid4()), path=path, side='LEFT', line=10, commit=made['head'], text=words)]}, f)
    pending = kind in ('pending', 'undo', 'absorbed', 'legacy')
    if pending:
        item['pending'] = {'id': 'PRR_%d' % n, 'body': ''}
        def add(line, body, side):
            message = text(hub.viewer, body, 1, 'PRRC', state='PENDING')
            item['threads'].append(thread(path, line, [message], review=item['pending']['id'], side=side))
        if kind == 'undo': add(10, words, 'LEFT')
        if kind == 'absorbed': add(1, words, 'RIGHT')
        add(11, 'Other pending comment', 'RIGHT')
    open_page(n)
    if kind in ('undo', 'absorbed'):
        if when == 'visited':
            changes('+1 -1')
            k('pulls', 'side', 'conversation')
        k('pulls', 'review', 'on')
        d = settle(lambda d: writing(d)['reviewing'] and len(writing(d)['pending']) == 2 and shown(d)['side'] == 'conversation', label=label)
        assert shown(d)['changes'] == ('ready' if when == 'visited' else 'none'), label
        hold_at('toast')
        k('pulls', 'takeOut', item['threads'][0]['comments'][0]['id'])
        settle(lambda d: not writing(d)['sending'] and len(writing(d)['pending']) == 1, label='taken out')
        k('pulls', 'review', 'off')
        k('pulls', 'bringBack')
        k('release', 'toast')
    elif kind != 'legacy':
        changes('+1 -1')
        k('pulls', 'write', 'old', 10, path)
        k('pulls', 'written', words)
    start = 'RIGHT1 ' if kind == 'absorbed' else 'LEFT10 '
    until(lambda d: start in str(writing(d)['lines']) and any(line['text'] == words for line in saved(n)), label='saved ' + label)
    if when == 'restart': quit_app()
    tip = made['first' if moves else 'other']
    base = made['first' if moves else 'start']
    item.update(base=tip, files=changed(made['branch'].root, base, made['head']))
    assert item['head'] == made['head']
    if when == 'restart':
        relaunch(mode, *hub.arguments)
        show_tab('powerlens')
        d = settle(lambda d: pulls(d)['stage'] == 'ready', label='list after restart')
        if not shown(d) or shown(d)['number'] != n: open_page(n)
    on_file = kind in ('absorbed', 'legacy')
    expected = 11 if moves else 10
    if when != 'direct':
        before = hub.count('PullRequestDetails')
        k('pulls', 'reload')
        stats = '+0 -1' if moves else '+1 -1'
        settle(lambda d: hub.count('PullRequestDetails') > before and not shown(d)['reading'] and stats in str(shown(d)['files']), label=label)
        d = changes(stats)
        place = ' of ' if on_file else 'LEFT%d ' % expected
        assert place in str(writing(d)['lines']), (label, writing(d)['lines'])
    k('pulls', 'resume')
    settle(lambda d: words in str(writing(d)['lines']), label='text kept')
    before = len(hub.asked)
    k('pulls', 'send', 'single' if kind == 'single' else 'review')
    d = settle(lambda d: not writing(d)['sending'], label='sent ' + label)
    requests = [(name, variables['input']) for name, variables in hub.asked[before:] if name in ('AddPullRequestReview', 'AddPullRequestReviewThread')]
    assert len(requests) == 1 and not writing(d)['lines'], (label, requests, writing(d)['lines'])
    name, sent = requests[0]
    assert (name == 'AddPullRequestReviewThread') == pending, (label, name)
    placement = sent['threads'][0] if 'threads' in sent else sent
    if on_file:
        assert placement['body'] == words and placement['path'] == path and 'line' not in placement and placement['subjectType'] == 'FILE', sent
        print(label, 'FILE', flush=True)
        return
    assert (placement['body'], placement['path'], placement.get('side'), placement.get('line')) == (words, path, 'LEFT', expected), (label, sent)
    print(label, 'LEFT', expected, flush=True)


launch_prepared(mode, prepare=on_ssh(then=prepare), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='PR list')
    for n, (when, moves) in enumerate((('unseen', True), ('visited', True), ('unseen', False), ('visited', False)), 21):
        run(n, 'undo', when, moves)
    run(37, 'absorbed', 'unseen')
    run(38, 'legacy', 'reload')
    run(39, 'undo', 'restart')
    for i, kind in enumerate(('single', 'begin', 'pending')):
        for j, when in enumerate(('direct', 'reload', 'restart')):
            run(25 + 3 * i + j, kind, when)
        run(34 + i, kind, ('reload', 'restart', 'direct')[i], False)
    print('OK t_pullanchors', mode)
finally:
    quit_app()
