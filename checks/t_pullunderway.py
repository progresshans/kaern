"""t_pullunderway.py [light|dark] — what is on its way to GitHub while something else happens (a stand-in answers for it, github.py,
and does what it's asked).

Clicks that come before GitHub answered the last one count: it ends up with what shows. What didn't get through leaves everything
else as it is. A review waits for all that goes out with it, and what's written while one is thrown away is for the next."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
import pullpages
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
made = {}
PAGE = lambda: hub.pages[15]


def writing(d): return shown(d)['writing']
def sent(label): return settle(lambda d: not writing(d)['sending'], label=label)
def comments(d): return {line.split(' ')[0]: line for line in writing(d)['comments']}
def last(kind): return next(e for k_, e in reversed(PAGE()['timeline']) if k_ == kind)


launch_prepared(mode, prepare=on_ssh(then=lambda: made.update(board_page(hub))), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='the list')
    d = open_page(15)
    a = shown(d)['threads'][0]

    # --- Switched again before GitHub answered: it ends up with what shows, however fast the clicks come.
    def writes_while(first, *more, says=None):
        """`first` waits for GitHub's answer while `more` is clicked. Returns the dump after, and what GitHub was told. `says`: the
        toast about what went wrong."""
        before = len(hub.asked)
        def writes(): return [name for name, _ in hub.asked[before:] if name.endswith(('AsViewed', 'ReviewThread', 'Reaction'))]
        hub.hold.clear()
        k('pulls', *first); until(lambda d: writes(), label='on its way: ' + first[0])
        for step in more: k('pulls', *step)
        sync(); hub.hold.set()
        if says: until(lambda d: toast(d) == says, label=says)
        return sent('all of it: ' + first[0]), writes()
    theirs = next(i for i in comments(d) if 'sungho-lee' in comments(d)[i] and i.startswith('IC'))
    is_viewed = lambda d: [' viewed ' in f for f in shown(d)['files']]
    on_github = lambda: [f['viewed'] == 'VIEWED' for f in PAGE()['files']]
    k('pulls', 'viewed', MARKER); sent('one file')
    d, asked = writes_while(('viewed', TRACKER), ('viewed', TRACKER))
    assert asked == ['MarkFilesAsViewed', 'UnmarkFilesAsViewed'] and is_viewed(d) == on_github() == [False, True, False], (asked, is_viewed(d), on_github())
    d, asked = writes_while(('viewed', TRACKER), ('viewed', TRACKER), ('viewed', TRACKER))
    assert asked == ['MarkFilesAsViewed'] and is_viewed(d) == on_github() == [True, True, False], (asked, is_viewed(d), on_github())
    # Others meanwhile go out together after it.
    d, asked = writes_while(('viewed', TRACKER), ('viewed', MARKER), ('viewed', RECOVERY), ('viewed', TRACKER))
    assert is_viewed(d) == on_github() == [True, False, True] and len(asked) == 3, (asked, is_viewed(d), on_github())
    k('pulls', 'viewed', TRACKER); k('pulls', 'viewed', RECOVERY); k('pulls', 'viewed', MARKER)
    d = sent('as it was')
    assert is_viewed(d) == on_github() == [False, True, False], (is_viewed(d), on_github())
    # Thirty at once, and GitHub is gone after the first request: the twenty-five it marked stay marked.
    hub.pages[14] = page(files=[pullpages.file('Sources/F%02d.swift' % i, 1, 0) for i in range(30)])
    answers = iter((None, 'silence')); hub.troubles['MarkFilesAsViewed'] = lambda: next(answers)
    open_page(14); k('pulls', 'viewedFolder', 'Sources/')
    until(lambda d: toast(d) == 'Couldn’t mark the files as viewed', label='not all of them'); d = sent('some of them')
    assert sum(is_viewed(d)) == 25 == sum(f['viewed'] == 'VIEWED' for f in hub.pages[14]['files']), sum(is_viewed(d))
    hub.troubles = {}
    k('pulls', 'reload'); settle(lambda d: writing(d)['note'] == '', label='GitHub answers after that')
    open_page(15)
    # A click while an answer from before it is about to be shown: it stays, and the page is read again.
    hold_at('pullPage')
    k('pulls', 'reload'); until(lambda d: 'pullPage' in d['driver']['holding'], label='an answer that is about to be shown')
    k('pulls', 'viewed', TRACKER)
    until(lambda d: on_github()[0] and not writing(d)['sending'], label='GitHub has the click')
    k('release', 'pullPage')
    d = settle(lambda d: not shown(d)['reading'], label='read again')
    assert is_viewed(d) == on_github() == [True, True, False], (is_viewed(d), on_github())
    k('pulls', 'viewed', TRACKER); d = sent('as it was again')
    # A conversation, and the reactions to one comment.
    unresolved = shown(d)['unresolved']
    d, asked = writes_while(('resolve', a, 'on'), ('resolve', a, 'off'))
    assert asked == ['ResolveReviewThread', 'UnresolveReviewThread'] and PAGE()['threads'][0]['resolved'] is None, asked
    assert shown(d)['unresolved'] == unresolved, (shown(d)['unresolved'], unresolved)
    d, asked = writes_while(('react', theirs, 'ROCKET'), ('react', theirs, 'HEART'), ('react', theirs, 'ROCKET'))
    assert sorted(asked) == ['AddReaction', 'AddReaction', 'RemoveReaction'] and '[HEART1*]' in comments(d)[theirs], (asked, comments(d)[theirs])
    k('pulls', 'react', theirs, 'HEART'); sent('no reaction')
    # GitHub takes the first, and can't be reached for the second: what shows is what it has.
    hub.troubles['UnresolveReviewThread'] = 'silence'
    d, _ = writes_while(('resolve', a, 'on'), ('resolve', a, 'off'), says='Couldn’t open the conversation again')
    assert PAGE()['threads'][0]['resolved'] == 'progresshans' and shown(d)['unresolved'] == unresolved - 1, (shown(d)['unresolved'], unresolved)
    hub.troubles = {}
    k('pulls', 'reload'); settle(lambda d: writing(d)['note'] == '', label='GitHub answers again')
    k('pulls', 'resolve', a, 'off'); sent('open again')
    hub.troubles['MarkFilesAsViewed'] = 'silence'
    d, _ = writes_while(('viewed', TRACKER), ('viewed', RECOVERY), says='Couldn’t mark the files as viewed')
    assert is_viewed(d) == on_github() == [False, True, False], (is_viewed(d), on_github())
    hub.troubles = {}
    k('pulls', 'reload'); settle(lambda d: writing(d)['note'] == '', label='GitHub answers once more')

    # --- A quote for a box whose text is on its way stays in it when that's gone.
    for post, target, box in ((('post',), last('IssueComment')['id'], lambda d: writing(d)['comment']), (('sendReply', a), PAGE()['threads'][0]['comments'][0]['id'], lambda d: writing(d)['replies'].get(a, ''))):
        if post[0] == 'post': k('pulls', 'comment', 'First thought')
        else: k('pulls', 'reply', a); k('pulls', 'answer', a, 'First thought')
        hub.hold.clear()
        k('pulls', *post); until(lambda d: writing(d)['sending'], label='on its way')
        k('pulls', 'quote', target); sync()
        hub.hold.set()
        d = sent('with a quote after it')
        assert box(d).startswith('> ') and 'First thought' not in box(d), box(d)
    k('pulls', 'cancelReply', a); k('pulls', 'comment', '')
    settle(lambda d: a not in writing(d)['replies'], label='the answer thrown away')

    # --- Two requests for a review at once, and the connection is gone: nobody shows as asked.
    k('pulls', 'asking', 'on'); d = settle(lambda d: 'yuna-seo' in writing(d)['people'], label='who can be asked'); k('pulls', 'asking', 'off')
    before = writing(settle(lambda d: not writing(d)['asking']))['reviewers']
    hub.hold.clear()
    for who in ('yuna-seo', 'minji-park'): k('pulls', 'ask', who)
    d = until(lambda d: len(writing(d)['sending']) == 2, label='two on their way')
    assert {'yuna-seo requested', 'minji-park requested'} <= set(writing(d)['reviewers']), writing(d)['reviewers']
    hub.trouble = 'silence'; hub.hold.set()
    d = sent('neither got through')
    assert sorted(writing(d)['reviewers']) == sorted(before), (before, writing(d)['reviewers'])
    hub.trouble = None
    k('pulls', 'reload'); settle(lambda d: shown(d)['problem'] == '', label='connected again')

    # --- Sent, and no answer came: the same words somewhere else aren't it, and in its own place they are.
    def without_answer(trouble, *post):
        """Sends something that never gets there ('silence'), or that does without saying so ('lost'), and reads GitHub again."""
        for name in ('AddComment', 'AddPullRequestReviewThreadReply', 'AddPullRequestReview'): hub.troubles[name] = trouble
        k('pulls', *post); settle(lambda d: shown(d)['problem'] == 'unreachable' and not writing(d)['sending'], label='no answer: ' + post[0])
        hub.troubles = {}
    def again():
        k('pulls', 'reload'); return settle(lambda d: shown(d)['problem'] == '', label='GitHub answers again')
    b, line = shown(d)['threads'][2], made['tracker'] + 1
    k('pulls', 'reply', a); k('pulls', 'answer', a, 'Done')
    without_answer('silence', 'sendReply', a)
    next(t for t in PAGE()['threads'] if t['id'] == b)['comments'].append(text('progresshans', 'Done', 0, 'PRRC'))
    PAGE()['timeline'].append(comment('progresshans', 'Done', 0))
    d = again(); assert writing(d)['replies'] == {a: 'Done'}, writing(d)['replies']
    without_answer('lost', 'sendReply', a)
    d = again(); assert writing(d)['replies'] == {}, writing(d)['replies']
    k('pulls', 'comment', 'Fine')
    without_answer('silence', 'post')
    PAGE()['threads'][0]['comments'].append(text('progresshans', 'Fine', 0, 'PRRC'))
    d = again(); assert writing(d)['comment'] == 'Fine', writing(d)['comment']
    without_answer('lost', 'post')
    d = again(); assert writing(d)['comment'] == '', writing(d)['comment']
    k('pulls', 'side', 'changes'); settle(lambda d: shown(d)['changes'] == 'ready', label='the changes')
    k('pulls', 'write', 'new', line, TRACKER); k('pulls', 'written', 'nit')
    without_answer('silence', 'send', 'single')
    PAGE()['threads'].append(thread(TRACKER, line - 1, [text('progresshans', 'nit', 0, 'PRRC')]))
    d = again(); assert writing(d)['lines'] == ['open RIGHT%d %s: nit' % (line, TRACKER)], writing(d)['lines']
    without_answer('lost', 'send', 'single')
    d = again(); assert writing(d)['lines'] == [], writing(d)['lines']
    k('pulls', 'side', 'conversation')

    # --- What's written while a review is thrown away is for the next one. When it can't be thrown away, its words are back.
    PAGE()['pending'] = {'id': 'PRR_old', 'body': ''}
    k('pulls', 'reload'); settle(lambda d: writing(d)['hasReview'], label='a review that was begun')
    def discard():
        k('pulls', 'review', 'on'); k('pulls', 'summary', 'The old words'); k('pulls', 'decide', 'changes'); k('pulls', 'discardReview'); k('confirm')
    hub.troubles['DeletePullRequestReview'] = 'silence'
    discard(); d = settle(lambda d: shown(d)['problem'] == 'unreachable' and not writing(d)['sending'], label='not thrown away')
    assert writing(d)['review'] == 'The old words' and writing(d)['decision'] == 'REQUEST_CHANGES' and writing(d)['hasReview'], writing(d)['review']
    hub.troubles = {}; again()
    hub.hold.clear()
    discard(); until(lambda d: writing(d)['sending'] == ['discard'], label='being thrown away')
    k('pulls', 'review', 'on'); k('pulls', 'summary', 'The new words')
    d = until(lambda d: writing(d)['review'] == 'The new words', label='words for the next one')
    assert not writing(d)['canSubmit'], 'not before the old one is gone'
    hub.hold.set(); d = sent('thrown away')
    assert writing(d)['review'] == 'The new words' and not writing(d)['hasReview'] and PAGE()['pending'] is None, writing(d)['review']
    k('pulls', 'review', 'off')

    # --- A review that was begun, in a conversation with many pages, one of it a long talk with your answer at its end: it can go out
    # once all that goes out with it is here.
    hub.pulls.append(pull(18, 'feat: a long talk', 'minji-park', 'feature/long-talk', opened=90, updated=1))
    talk = [thread('Sources/Talk.swift', i + 1, [text('minji-park', 'About line %d' % (i + 1), 80, 'PRRC')]) for i in range(43)]
    talk.append(thread('Sources/Talk.swift', 44, [text('progresshans', 'Not sent yet', 70, 'PRRC', state='PENDING')], review='PRR_begun'))
    talk[0]['comments'] += [text('minji-park', 'And %d' % i, 80 - i, 'PRRC') for i in range(58)] + [text('progresshans', 'Not sent either', 5, 'PRRC', state='PENDING')]
    hub.pages[18] = page(threads=talk, files=[pullpages.file('Sources/Talk.swift', 44, 0)])
    hub.pages[18]['pending'] = {'id': 'PRR_begun', 'body': ''}
    hub.more.clear()
    k('pulls', 'open', '18'); until(lambda d: shown(d) and shown(d)['number'] == 18 and shown(d)['has'] and shown(d)['partial'], label='the first page of it')
    k('pulls', 'review', 'on'); k('pulls', 'decide', 'approve')
    d = until(lambda d: writing(d)['reviewing'] and writing(d)['decision'] == 'APPROVE', label='the review')
    assert not writing(d)['canSubmit'] and writing(d)['pending'] == [], writing(d)['pending']
    snap('pullunderway-loading', mode, composite=True)
    before = hub.count('SubmitPullRequestReview')
    k('pulls', 'submit'); sync()
    assert hub.count('SubmitPullRequestReview') == before and hub.pages[18]['pending'], 'a comment nobody saw goes out with it'
    hub.more.set()
    d = settle(lambda d: not shown(d)['partial'] and len(writing(d)['pending']) == 2, label='all of it')
    assert writing(d)['canSubmit'] and writing(d)['pending'][0].endswith('Not sent either'), writing(d)['pending']
    # (What GitHub answers when a long talk is resolved has its beginning only.)
    long = talk[0]['id']
    k('pulls', 'review', 'off'); k('pulls', 'resolve', long); d = sent('resolved')
    assert next(t for t in writing(d)['threads'] if t.startswith(long)).endswith('resolved 60') and writing(d)['canSubmit'], writing(d)['threads'][0]
    k('pulls', 'unfold', long); settle(); snap('pullunderway-longtalk', mode)
    k('pulls', 'submit'); d = sent('the review')
    assert hub.pages[18]['pending'] is None and [hub.pages[18]['threads'][at]['comments'][-1]['state'] for at in (0, -1)] == ['SUBMITTED', 'SUBMITTED']
    hub.pulls.pop()
    k('pulls', 'decide', 'comment'); open_page(15)

    print('OK t_pullunderway', mode)
finally:
    hub.hold.set(); hub.more.set()
    quit_app()
