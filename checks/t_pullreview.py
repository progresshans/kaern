"""Submitting or discarding a pending review affects exactly what the reviewer saw.

A later page may fail independently, and a review may change on the web, even during a confirmation.
"""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *

mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board() + [pull(n, 'Review %d' % n, 'minji-park', 'topic/%d' % n) for n in range(20, 30)]


def writing(d): return shown(d)['writing']
def sent(): return settle(lambda d: not writing(d)['sending'] and not shown(d)['reading'], label='review request finished')
def pending(words): return text(hub.viewer, words, 1, 'PRRC', state='PENDING')


def review_page(number, count=1, public=1):
    words = [text('minji-park', 'Public %d' % i, 60, 'PRRC') for i in range(public)] + [pending('Note %d' % i) for i in range(count)]
    item = page(threads=[thread('Sources/One.swift', 1, words)], files=[file('Sources/One.swift', 2, 0)])
    item['pending'] = {'id': 'PRR_test%d' % number, 'body': ''}
    hub.pages[number] = item
    return item


def open_review(number, count=1):
    d = open_page(number)
    assert len(writing(d)['pending']) == count
    k('pulls', 'review', 'on')
    settle(lambda d: writing(d)['reviewing'], label='review open')


def dismiss(d):
    if d['active']['alert']:
        k('dismiss')
        settle(lambda d: not d['active']['alert'], label='dismissed')
    k('pulls', 'review', 'off')
    settle()


launch_prepared(mode, prepare=on_github(token='ghp_check'), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='ready')

    # An alias can fail even when GraphQL returns data. It must not look like the end of the thread.
    item = review_page(20, public=50)
    hub.troubles['PullRequestComments'] = (200, {}, {'data': {'t0': None}, 'errors': [
        {'type': 'RESOURCE_LIMITS_EXCEEDED', 'path': ['t0'], 'message': 'Query resource limit exceeded for a thread'}]})
    k('pulls', 'open', 20)
    d = settle(lambda d: shown(d) and shown(d)['number'] == 20 and not shown(d)['reading'], label='partial GraphQL error')
    k('pulls', 'review', 'on')
    k('pulls', 'decide', 'approve')
    d = settle(lambda d: writing(d)['decision'] == 'APPROVE', label='decision')
    assert not writing(d)['canSubmit'] and shown(d)['problem'] and not writing(d)['pending'], writing(d)['pending']
    k('pulls', 'submit')
    k('pulls', 'discardReview')
    d = sent()
    assert not d['active']['confirmation'] and hub.count('SubmitPullRequestReview') == 0 and item['pending']
    hub.troubles.clear()
    k('pulls', 'reload')
    d = settle(lambda d: writing(d)['canSubmit'] and len(writing(d)['pending']) == 1, label='the last comment is visible now')
    dismiss(d)

    # Changes from the web, even with the same number of comments. A failed check keeps local words.
    for number, change in enumerate(('added', 'edited', 'summary', 'head'), 21):
        item = review_page(number)
        open_review(number)
        k('pulls', 'summary', 'My local summary')
        if change == 'added':
            item['threads'].append(thread('Sources/One.swift', 2, [pending('Only on the web')], review=item['pending']['id']))
        elif change == 'edited': item['threads'][0]['comments'][-1]['body'] = 'New wording from web'
        elif change == 'summary': item['pending']['body'] = 'Changed on the web'
        else: item['head'] = 'f' * 40
        k('pulls', 'front')
        before = hub.count('SubmitPullRequestReview')
        k('pulls', 'submit')
        d = sent()
        assert hub.count('SubmitPullRequestReview') == before and item['pending'], change
        assert writing(d)['review'] == 'My local summary' and d['active']['alert'], (change, writing(d)['review'])
        if change == 'added': assert len(writing(d)['pending']) == 2, 'the review is read again'
        dismiss(d)

    # The review changed after the question had already been asked.
    item = review_page(25)
    open_review(25)
    k('pulls', 'summary', 'Keep these words')
    k('pulls', 'discardReview')
    until(lambda d: d['active']['confirmation'], label='confirmation dialog')
    item['threads'][0]['comments'].append(pending('Only on web after prompt'))
    k('confirm')
    d = sent()
    assert hub.count('DeletePullRequestReview') == 0 and item['pending'] and len(writing(d)['pending']) == 2
    assert writing(d)['review'] == 'Keep these words' and d['active']['alert']
    dismiss(d)

    # Losing the verification response is not an uncertain submission. An unrelated review cannot clear the summary.
    item = review_page(26)
    open_review(26)
    k('pulls', 'summary', 'Looks good')
    hub.troubles['VerifyPendingReview'] = 'silence'
    before = hub.count('SubmitPullRequestReview')
    k('pulls', 'submit')
    d = sent()
    assert hub.count('SubmitPullRequestReview') == before and item['pending'] and shown(d)['problem'] == 'unreachable'
    hub.troubles.clear()
    item['timeline'].append(review(hub.viewer, 'COMMENTED', 'Looks good', 0))
    k('pulls', 'reload')
    d = settle(lambda d: not shown(d)['problem'], label='verification can be retried')
    assert writing(d)['review'] == 'Looks good'
    # Losing the actual mutation response is different. On reconnect the same review is there and was submitted once.
    hub.troubles['SubmitPullRequestReview'] = 'lost'
    k('pulls', 'submit')
    d = sent()
    assert hub.count('SubmitPullRequestReview') == before + 1 and item['pending'] is None and shown(d)['problem'] == 'unreachable'
    hub.troubles.clear()
    k('pulls', 'reload')
    d = settle(lambda d: not shown(d)['problem'] and not writing(d)['review'], label='confirmed on reconnect')
    assert hub.count('SubmitPullRequestReview') == before + 1
    dismiss(d)

    # A valid review spanning two verification pages is submitted exactly once.
    item = review_page(27, count=101)
    open_review(27, 101)
    before, verified = hub.count('SubmitPullRequestReview'), hub.count('VerifyPendingReview')
    k('pulls', 'submit')
    d = sent()
    assert hub.count('SubmitPullRequestReview') == before + 1 and hub.count('VerifyPendingReview') == verified + 2
    assert item['pending'] is None and all(c['state'] == 'SUBMITTED' for c in item['threads'][0]['comments'])

    # A replacement summary during the confirmation cannot be cleared by the old confirmation.
    item = review_page(28)
    open_review(28)
    k('pulls', 'summary', 'Before asking')
    k('pulls', 'discardReview')
    until(lambda d: d['active']['confirmation'], label='discard the original words')
    k('pulls', 'summary', 'New words')
    k('confirm')
    d = sent()
    assert hub.count('DeletePullRequestReview') == 0 and item['pending'] and writing(d)['review'] == 'New words'

    # A second client cannot invalidate a file-only comment and then lose its own words to automatic cleanup.
    item = review_page(29)
    item['pending'] = None
    item['threads'] = []
    open_page(29)
    k('pulls', 'write', 'new', 0, 'Sources/One.swift')
    k('pulls', 'written', 'Only this file')
    before = hub.count('SubmitPullRequestReview')
    with hub.delay_reply('AddPullRequestReviewThread') as held:
        k('pulls', 'send', 'single')
        until(lambda d: held.is_set(), label='temporary review with a comment')
        item['threads'][0]['comments'].append(pending('From another client'))
    d = sent()
    assert hub.count('DeletePullRequestReview') == 0 and hub.count('SubmitPullRequestReview') == before and item['pending']
    assert len(writing(d)['pending']) == 2 and d['active']['alert']
    dismiss(d)

    # Checking the head failed before any line comment was attempted. Equal words arriving later are not its receipt.
    item = review_page(14)
    open_page(14)
    k('pulls', 'write', 'new', 2, 'Sources/One.swift')
    k('pulls', 'written', 'Still local')
    before = hub.count('AddPullRequestReviewThread')
    hub.troubles['PullRequestCommits'] = 'silence'
    k('pulls', 'send', 'review')
    d = sent()
    assert shown(d)['problem'] == 'unreachable' and hub.count('AddPullRequestReviewThread') == before
    hub.troubles.clear()
    item['threads'].append(thread('Sources/One.swift', 2, [pending('Still local')], review=item['pending']['id']))
    k('pulls', 'reload')
    d = settle(lambda d: not shown(d)['problem'] and len(writing(d)['pending']) == 2, label='same words on the web')
    assert any(line.endswith(': Still local') for line in writing(d)['lines']), writing(d)['lines']
    print('OK t_pullreview', mode)
finally:
    quit_app()
