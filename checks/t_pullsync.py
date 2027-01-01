"""Replies delivered out of order. Each older response is already complete on the stand-in while a newer change is made.

The list, a thread and the draft on disk must keep the newer change. Also covers a send that survives its original tab.
"""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *

mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
talk = thread('Sources/First.swift', 1, [text('minji-park', 'Point one', 1, 'PRRC')])
hub.pages[15] = page(threads=[talk], files=[file(talk['path'], 1, 0)])


def writing(d): return shown(d)['writing']
def finished(label): return settle(lambda d: not writing(d)['sending'] and not shown(d)['reading'], label=label)
def comment(d, id): return next(t for t in writing(d)['comments'] if t.startswith(id + ' '))


def reopen():
    k('close', 'powerlens')
    until(lambda d: tab(d, 'powerlens') is None, label='closed repository')
    k('open', PL)
    return settle(lambda d: active_name(d) == 'powerlens' and pulls(d)['stage'] == 'ready', label='reopened repository')


launch_prepared(mode, prepare=on_github(token='ghp_check'), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('pulls', 'list')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='ready')

    # The first Closed page predates a refresh that already saw #12 open again.
    with hub.delay_reply('PullRequestPage') as held:
        k('pulls', 'closed', 'on')
        until(lambda d: held.is_set() and pulls(d)['readingMore'], label='first closed page on its way')
        next(p for p in hub.pulls if p['number'] == 12)['state'] = 'OPEN'
        k('pulls', 'refresh')
        until(lambda d: pulls(d)['counts']['all'] == 6 and not pulls(d)['reading'] and numbers(d) == [10, 9], label='newer closed list')
    d = settle(lambda d: not pulls(d)['readingMore'], label='earlier closed page arrived')
    assert numbers(d) == [10, 9] and pulls(d)['closedCounts']['all'] == 2 and 12 in pulls(d)['sidebar'], numbers(d)
    k('pulls', 'closed', 'off')

    # The opposite order: Closed is chosen during an open-only refresh and comes in first.
    reopened = next(p for p in hub.pulls if p['number'] == 12)
    reopened['state'] = 'CLOSED'
    k('pulls', 'refresh')
    settle(lambda d: pulls(d)['counts']['all'] == 5 and not pulls(d)['reading'], label='back to the original list')
    hub.first.clear()
    k('pulls', 'refresh')
    until(lambda d: pulls(d)['reading'], label='open refresh')
    k('pulls', 'closed', 'on')
    until(lambda d: numbers(d) == [12, 10, 9] and pulls(d)['reading'], label='closed first')
    reopened['state'] = 'OPEN'
    hub.first.set()
    d = settle(lambda d: not pulls(d)['reading'] and not pulls(d)['readingMore'], label='open last')
    assert numbers(d) == [10, 9] and 12 in pulls(d)['sidebar'], numbers(d)
    k('pulls', 'closed', 'off')

    # Resolve and a reaction are independent even when they affect the same thread. The reaction also survives a failed reopen.
    open_page(15)
    tid, cid = talk['id'], talk['comments'][0]['id']
    for request, state in [('ResolveReviewThread', 'on'), ('UnresolveReviewThread', 'off')]:
        if state == 'off': hub.troubles[request] = (200, {}, {'data': {'done': None}, 'errors': [{'type': 'RATE_LIMITED', 'message': 'Rate limit'}]})
        with hub.delay_reply(request) as held:
            k('pulls', 'resolve', tid, state)
            until(lambda d: held.is_set() and 'resolve:' + tid in writing(d)['sending'], label=request)
            if state == 'on': k('pulls', 'unfold', tid)
            k('pulls', 'react', cid, 'HEART')
            until(lambda d: ('HEART1*' in comment(d, cid)) == (state == 'on') and writing(d)['sending'] == ['resolve:' + tid]
                  and hub.count('AddReaction' if state == 'on' else 'RemoveReaction') == 1, label='reaction accepted')
        d = finished('resolution answer')
        assert ('HEART1*' in comment(d, cid)) == ('HEART' in talk['comments'][0]['reactions']), comment(d, cid)
        assert 'resolved' in writing(d)['threads'][0] and talk['resolved'] == hub.viewer, writing(d)['threads']
    hub.troubles.clear()
    k('pulls', 'reload')
    settle(lambda d: shown(d)['problem'] == '', label='connected again')

    # A refusal captured before a successful change cannot erase the page. Recheck once the write has finished.
    hub.troubles['PullRequestDetails'] = github.NO_PERMISSION
    before = hub.count('PullRequestDetails')
    with hub.delay_reply('PullRequestDetails') as held:
        k('pulls', 'reload')
        until(lambda d: held.is_set() and shown(d)['reading'], label='old refusal')
        hub.troubles.clear()
        k('pulls', 'react', cid, 'ROCKET')
        until(lambda d: 'ROCKET1*' in comment(d, cid) and not writing(d)['sending'], label='reaction before refusal')
    d = finished('fresh read after refusal')
    assert not shown(d)['problem'] and 'ROCKET1*' in comment(d, cid) and hub.count('PullRequestDetails') == before + 2

    # Requests for the same page coalesce while two different changes are in flight.
    before = hub.count('PullRequestDetails')
    with hub.delay_reply('UnresolveReviewThread') as last:
        with hub.delay_reply('AddReaction') as first:
            k('pulls', 'resolve', tid, 'off')
            k('pulls', 'react', cid, 'HEART')
            until(lambda d: first.is_set() and last.is_set(), label='both writes on their way')
            for _ in range(3): k('pulls', 'reload')
            sync()
        until(lambda d: writing(d)['sending'] == ['resolve:' + tid], label='only one left')
        assert hub.count('PullRequestDetails') == before, 'do not read in the middle of the writes'
    d = finished('one read after both changes')
    assert hub.count('PullRequestDetails') == before + 1 and 'HEART1*' in comment(d, cid) and 'open' in writing(d)['threads'][0]

    # The list read started before a review. Its answer must not bring the request for review back.
    with hub.delay_reply('PullRequests') as held:
        k('pulls', 'refresh')
        d = until(lambda d: held.is_set() and pulls(d)['reading'] and not shown(d)['reading'], label='list on its way')
        assert row(d, 15)['review'] == 'waitingOnYou'
        k('pulls', 'review', 'on')
        k('pulls', 'summary', 'Review from the app')
        k('pulls', 'submit')
        until(lambda d: not writing(d)['sending'] and not shown(d)['reading'] and row(d, 15)['review'] == 'approved', label='review in list')
    d = settle(lambda d: not pulls(d)['reading'], label='list caught up')
    assert row(d, 15)['review'] == shown(d)['review'] == 'approved' and pulls(d)['counts']['review'] == 0, pulls(d)['counts']

    # An acknowledgement can consume appended quotes, but not an edit that happens to end up with the same text.
    k('pulls', 'reply', tid)
    k('pulls', 'answer', tid, 'Same words')
    with hub.delay_reply('AddPullRequestReviewThreadReply') as held:
        k('pulls', 'sendReply', tid)
        until(lambda d: held.is_set(), label='reply in flight')
        k('pulls', 'answer', tid, 'A new answer')
        k('pulls', 'answer', tid, 'Same words')
        sync()
    d = finished('acknowledged an earlier version')
    assert writing(d)['replies'].get(tid) == 'Same words', writing(d)['replies']

    # Reviewing without a concurrent list read also updates the last list on disk for an offline reopen.
    next(p for p in hub.pulls if p['number'] == 16)['asked'] = [hub.viewer]
    k('pulls', 'list')
    k('pulls', 'refresh')
    settle(lambda d: row(d, 16)['review'] == 'waitingOnYou', label='another review requested')
    open_page(16)
    k('pulls', 'summary', 'Ready')
    k('pulls', 'submit')
    d = finished('reviewed before closing')
    assert row(d, 16)['review'] == 'approved'
    hub.trouble = 'silence'
    d = reopen()
    assert row(d, 16)['review'] == 'approved' and pulls(d)['counts']['review'] == 0, row(d, 16)
    hub.trouble = None
    k('pulls', 'refresh')
    settle(lambda d: not pulls(d)['reading'] and not pulls(d)['problem'], label='back online')

    # Keep a new draft from the reopened editor, including one beginning with the old words. An independent box survives too.
    open_page(16)
    path = session().removesuffix('.json') + '.drafts/github.com/progresshans/powerlens/16.json'
    def saved():
        try:
            with open(path) as f: return json.load(f)
        except FileNotFoundError: return {}
    old, new = 'Previous draft', 'Previous draft rewritten'
    k('pulls', 'comment', old)
    until(lambda d: saved().get('comment') == old, label='old draft on disk')
    with hub.delay_reply('AddComment') as held:
        k('pulls', 'post')
        until(lambda d: held.is_set() and writing(d)['sending'] == ['comment'], label='send under way')
        reopen()
        d = open_page(16)
        assert writing(d)['sending'] == ['comment'], 'the send belongs to the PR, even after closing its tab'
        k('pulls', 'post')
        k('pulls', 'comment', new)
        k('pulls', 'summary', 'Independent')
        until(lambda d: saved().get('comment') == new and saved().get('review') == 'Independent', label='new drafts on disk')
    d = finished('previous send finished')
    assert hub.count('AddComment') == 1 and writing(d)['comment'] == new, writing(d)['comment']
    assert any(c.endswith(': ' + old) for c in writing(d)['comments']), 'the new page also learns the outcome'
    quit_app()
    assert saved().get('comment') == new and saved().get('review') == 'Independent', saved()
    relaunch(mode, *hub.arguments)
    show_tab('powerlens')
    d = open_page(16)
    assert writing(d)['comment'] == new and writing(d)['review'] == 'Independent', writing(d)['comment']

    # The same pull request open in two windows, here with a worktree in the second one: what's typed into one box is in the other
    # at once. Else the next key there would bring back what it had.
    k('pulls', 'focusComment')
    settle(lambda d: writing(d)['typing'] == new, label='first editor')
    k('newWindow'); until(lambda d: d['welcome']['open'], label='the start window')
    k('open', os.path.join(SAMPLES, 'powerlens-hotfix'))
    until(lambda d: len(d['windows']) == 2 and not d['welcome']['open'], label='the second window')
    k('useWindow', '1')
    settle(lambda d: active_name(d) == 'powerlens-hotfix' and pulls(d)['stage'] == 'ready', label='the worktree')
    d = open_page(16)
    assert writing(d)['boxes'] == [new, new], writing(d)['boxes']
    k('pulls', 'focusComment')
    settle(lambda d: writing(d)['typing'] == new, label='second editor')
    # Don't refocus the editor when changing windows. That would mask a stale native text buffer.
    def in_window(index, name, expected):
        k('useWindow', str(index))
        d = settle(lambda d: active_name(d) == name and shown(d)['number'] == 16, label=name)
        assert writing(d)['typing'] == writing(d)['comment'] == expected, writing(d)
        assert writing(d)['boxes'] == [expected, expected], writing(d)['boxes']
    in_window(0, 'powerlens', new)
    k('pulls', 'type', '-A')
    in_window(1, 'powerlens-hotfix', new + '-A')
    k('pulls', 'type', '-B')
    in_window(0, 'powerlens', new + '-A-B')
    until(lambda d: saved().get('comment') == new + '-A-B', label='both edits saved')
    in_window(1, 'powerlens-hotfix', new + '-A-B')
    k('pulls', 'undoTyping')
    in_window(0, 'powerlens', new + '-A')
    in_window(1, 'powerlens-hotfix', new + '-A')
    k('pulls', 'redoTyping')
    in_window(0, 'powerlens', new + '-A-B')
    # A syllable stays marked in the box that owns the input method. A further edit from the other
    # window ends the composition once, without feeding the earlier text back into the draft.
    k('pulls', 'mark', '한')
    d = settle(lambda d: writing(d)['marking'], label='composing in one editor')
    assert writing(d)['boxes'] == [new + '-A-B한'] * 2
    in_window(1, 'powerlens-hotfix', new + '-A-B한')
    k('pulls', 'type', '글')
    in_window(0, 'powerlens', new + '-A-B한글')
    assert not writing(full_dump())['marking']
    in_window(1, 'powerlens-hotfix', new + '-A-B한글')
    k('pulls', 'quote', next(c for c in writing(d)['comments'] if ': ' + old in c).split(' ')[0])
    settle(lambda d: writing(d)['typing'], label='the box with the keyboard')
    k('pulls', 'type', 'typed in the worktree')
    d = settle(lambda d: 'typed in the worktree' in writing(d)['comment'], label='typed')
    assert writing(d)['boxes'] == [writing(d)['comment']] * 2, writing(d)['boxes']
    k('closeWindow')
    until(lambda d: len(d['windows']) == 1, label='the second editor closed')
    k('useWindow', 'off')
    d = settle(lambda d: len(writing(d)['boxes']) == 1, label='one editor remains')
    previous = writing(d)['comment']
    k('pulls', 'type', '!')
    until(lambda d: saved().get('comment') == previous + '!', label='remaining editor saves')
    print('OK t_pullsync', mode)
finally:
    hub.first.set()
    quit_app()
