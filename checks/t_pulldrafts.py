"""t_pulldrafts.py [light|dark] — what you wrote on a pull request and haven't sent, and what is on its way (a stand-in answers for
GitHub, github.py, and does what it's asked).

What wasn't sent stays: when the page is left, when Kaern quits, without a connection, with its own repository when another one is
chosen, and under its lines when there are new commits. Nothing goes out twice when an answer got lost, and nothing goes out by
itself. Clicks that come before GitHub answered the last one count: it ends up with what shows."""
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
def file(): return session()[:-len('.json')] + '.drafts/github.com/progresshans/powerlens/15.json'


NOTES = 'docs/NOTES.md'
def notes(*new, top=0):
    """Sixty lines, some of them new, with `top` more before them."""
    return ''.join('first %d\n' % i for i in range(top)) + ''.join('line %d%s\n' % (i, ' is new' if i in new else '') for i in range(1, 61))


def prepare():
    """#15, and #14 with a file of notes and a commit that comes later."""
    made.update(board_page(hub))
    branch = Branch()
    start = branch.commit('docs: notes', {NOTES: notes()}, 'minji-park', 100)
    made['notes'] = branch.commit('docs: a new line', {NOTES: notes(30)}, 'minji-park', 90)
    made['later'] = branch.commit('docs: more of it', {NOTES: notes(30, 32, top=2)}, 'minji-park', 5)
    made['latest'] = branch.commit('docs: even more', {NOTES: notes(30, 32, 33, top=5)}, 'minji-park', 1)
    made['newest'] = branch.commit('docs: one line back', {NOTES: notes(32, 33, top=5)}, 'minji-park', 0)
    branch.push('refs/pull/14/head', made['notes'])
    hub.pages[14] = page(head=made['notes'], base=start, files=changed(branch.root, start, made['notes']))
    made.update(notes_root=branch.root, notes_base=start)


launch_prepared(mode, prepare=on_ssh(then=prepare), extra=hub.arguments)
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

    # --- What isn't sent stays: here, on another page, after a restart. Without an answer it's not sent twice.
    hub.troubles['AddComment'] = 'silence'
    k('pulls', 'comment', 'This stays\\nuntil it can go.')
    k('pulls', 'post')
    d = settle(lambda d: writing(d)['note'], label='no answer')
    assert writing(d)['comment'] == 'This stays\nuntil it can go.' and writing(d)['note'] == 'Stays as a draft until GitHub answers' and shown(d)['notice'].startswith('Couldn’t reach'), writing(d)['note']
    snap('pulldrafts-away', mode)
    k('pulls', 'post')
    settle()
    assert hub.count('AddComment') == 1, 'nothing goes out while GitHub can’t be asked'
    hub.troubles['AddComment'] = 'lost'
    k('pulls', 'reload')
    settle(lambda d: writing(d)['note'] == '', label='GitHub answers again')
    assert hub.count('AddComment') == 1, 'nothing goes out by itself'
    k('pulls', 'post')
    d = settle(lambda d: writing(d)['note'], label='it was sent, and the answer got lost')
    hub.troubles = {}
    k('pulls', 'reload')
    d = settle(lambda d: writing(d)['note'] == '' and writing(d)['comment'] == '', label='GitHub has it: the draft goes')
    assert sum(1 for kind, e in PAGE()['timeline'] if kind == 'IssueComment' and e['body'].startswith('This stays')) == 1
    k('pulls', 'comment', 'Half a thought')
    k('pulls', 'side', 'changes'); settle(lambda d: shown(d)['changes'] == 'ready', label='the changes')
    k('diff', 'unified')
    line = made['tracker'] + 1
    k('pulls', 'write', 'new', line, TRACKER)
    k('pulls', 'written', 'And half of another')
    open_page(16)
    d = open_page(15)
    assert writing(d)['comment'] == 'Half a thought' and writing(d)['lines'] == ['draft RIGHT%d %s: And half of another' % (line, TRACKER)], writing(d)

    # --- Another of the remotes' repositories has a #15, too. What's written stays with its own, also when the other one is chosen
    # while it's on its way.
    OTHER = 'someone/powerlens'
    hub.others[OTHER] = [pull(15, 'try: a darker menu bar icon', 'someone', 'try/darker-icon', checks=None)]
    g(PL, 'remote', 'add', 'mine', 'git@github.com:%s.git' % OTHER)
    settle(lambda d: OTHER in pulls(d)['sources'], label='two repositories')
    def draft(name):
        path = file().replace(REPOSITORY, name)
        return json.load(open(path))['comment'] if os.path.exists(path) else ''
    def choose(name):
        k('pulls', 'list'); k('pulls', 'choose', name)
        return until(lambda d: pulls(d)['source'] == name and row_title(d) == titles[name], label=name)
    def row_title(d): return next((r['title'] for r in pulls(d)['rows'] if r['n'] == 15), '')
    titles = {REPOSITORY: 'fix: keep shortfall markers after recovery', OTHER: 'try: a darker menu bar icon'}
    choose(OTHER)
    open_page(15)
    k('pulls', 'comment', 'For the fork')
    until(lambda d: draft(OTHER) == 'For the fork', label='its draft on disk')
    choose(REPOSITORY)
    d = open_page(15)
    assert writing(d)['comment'] == 'Half a thought' and len(writing(d)['lines']) == 1, writing(d)
    k('pulls', 'comment', 'For the original')
    until(lambda d: draft(REPOSITORY) == 'For the original', label='another draft')
    hub.hold.clear()
    k('pulls', 'post'); until(lambda d: writing(d)['sending'], label='on its way')
    choose(OTHER)
    hub.hold.set()
    d = settle(lambda d: last('IssueComment')['body'] == 'For the original' and draft(REPOSITORY) == '', label='it was sent, and its draft is gone')
    assert draft(OTHER) == 'For the fork' and row_title(d) == titles[OTHER], (draft(OTHER), row_title(d))
    # Chosen again and opened before the answer: it's still on its way there, and gone from the box after.
    choose(REPOSITORY)
    open_page(15)
    k('pulls', 'comment', 'One more')
    hub.hold.clear()
    k('pulls', 'post'); until(lambda d: writing(d)['sending'], label='on its way again')
    choose(OTHER); choose(REPOSITORY)
    k('pulls', 'open', 15)
    until(lambda d: shown(d) and shown(d)['number'] == 15 and writing(d)['sending'], label='back on its page')
    hub.hold.set()
    d = sent('it arrived')
    assert writing(d)['comment'] == '' and len(writing(d)['lines']) == 1 and last('IssueComment')['body'] == 'One more', writing(d)
    g(PL, 'remote', 'remove', 'mine')
    settle(lambda d: pulls(d)['sources'] == [REPOSITORY], label='one repository')
    k('pulls', 'comment', 'Half a thought')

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
    k('pulls', 'cancelReply', a); k('pulls', 'comment', 'Half a thought')
    settle(lambda d: a not in writing(d)['replies'], label='the answer thrown away')

    # --- A new commit while comments on lines wait: they go along with their lines, the one that's being written too. One whose
    # line changed stays with its commit: GitHub takes it as a single comment there, and in a review it goes on the file.
    open_page(14)
    k('pulls', 'side', 'changes'); settle(lambda d: shown(d)['changes'] == 'ready', label='the notes')
    for side, line_, more, words in (('new', 32, None, 'It changes'), ('new', 31, 32, 'These, too'), ('old', 29, None, 'As it was')):
        k('pulls', 'write', side, line_, NOTES)
        if more: k('pulls', 'extend', side, more, NOTES)
        k('pulls', 'written', words)
    k('pulls', 'write', 'new', 30, NOTES)
    settle(lambda d: writing(d)['typing'] == '', label='the box under line 30')
    k('pulls', 'type', 'Still wri')
    until(lambda d: writing(d)['lines'][-1] == 'open RIGHT30 %s: Still wri' % NOTES, label='being written')
    g(made['notes_root'], 'push', '-q', '-f', 'origin', made['later'] + ':refs/pull/14/head')
    hub.pages[14].update(head=made['later'], files=changed(made['notes_root'], made['notes_base'], made['later']))
    k('pulls', 'reload')
    was = made['notes'][:7]
    d = settle(lambda d: writing(d)['lines'][-1].startswith('open RIGHT32 '), label='the lines moved along')
    assert writing(d)['lines'] == ['draft RIGHT32 of %s %s: It changes' % (was, NOTES), 'draft RIGHT31-32 of %s %s: These, too' % (was, NOTES), 'draft LEFT29 %s: As it was' % NOTES,
                                   'open RIGHT32 %s: Still wri' % NOTES], writing(d)['lines']
    assert writing(d)['typing'] == 'Still wri', 'the box keeps the keyboard: %r' % writing(d)['typing']
    k('pulls', 'type', 'ting')
    snap('pulldrafts-moved', mode)
    def told(name): return [v['input'] for n, v in hub.asked if n == name][-1]
    k('pulls', 'resume')
    settle(lambda d: writing(d)['lines'][0].startswith('open RIGHT32 of '), label='the one that stayed behind')
    snap('pulldrafts-behind', mode)
    k('pulls', 'send', 'single'); sent('a single comment')
    assert told('AddPullRequestReview')['commitOID'] == made['notes'] and told('AddPullRequestReview')['threads'][0]['line'] == 32, told('AddPullRequestReview')
    # The review begins with the version there is now.
    k('pulls', 'resume'); k('pulls', 'send', 'review'); d = sent('begun on the file')
    assert told('AddPullRequestReview') == {'pullRequestId': 'PR_14', 'commitOID': made['later']}, told('AddPullRequestReview')
    assert told('AddPullRequestReviewThread')['subjectType'] == 'FILE' and 'line' not in told('AddPullRequestReviewThread'), told('AddPullRequestReviewThread')
    k('pulls', 'resume'); k('pulls', 'send', 'review'); sent('the old side')
    assert (told('AddPullRequestReviewThread')['line'], told('AddPullRequestReviewThread')['side']) == (29, 'LEFT'), told('AddPullRequestReviewThread')
    k('pulls', 'resume'); k('pulls', 'send', 'review'); d = sent('the one that moved')
    assert told('AddPullRequestReviewThread')['line'] == 32 and told('AddPullRequestReviewThread')['body'] == 'Still writing' and writing(d)['lines'] == [], told('AddPullRequestReviewThread')
    # Commits that Kaern hasn't heard of yet: it asks before it adds to the review, since GitHub counts the lines in the last one.
    for commit_, line_, there, says in (('latest', 32, 35, 'Added to your review · send it with Review'),
                                        ('newest', 35, None, 'Added to your review, on the file: its lines changed since')):
        g(made['notes_root'], 'push', '-q', '-f', 'origin', made[commit_] + ':refs/pull/14/head')
        hub.pages[14].update(head=made[commit_], files=changed(made['notes_root'], made['notes_base'], made[commit_]))
        k('pulls', 'write', 'new', line_, NOTES); k('pulls', 'written', 'Before the ' + commit_); k('pulls', 'send', 'review')
        until(lambda d: toast(d) == says, label=says); d = sent('a comment before the ' + commit_)
        said = told('AddPullRequestReviewThread')
        assert said['body'] == 'Before the ' + commit_ and said.get('line') == there and writing(d)['lines'] == [], said

    # --- Words a review was begun with on the web: they're in its box, and gone when they were taken out.
    hub.pages[14]['pending']['body'] = 'Begun on the web'
    k('pulls', 'reload'); settle(lambda d: not shown(d)['reading'], label='read again')
    k('pulls', 'review', 'on'); settle(lambda d: writing(d)['review'] == 'Begun on the web', label='its words')
    k('pulls', 'summary', ''); k('pulls', 'review', 'off'); settle(lambda d: not writing(d)['reviewing'])
    k('pulls', 'review', 'on'); d = settle(lambda d: writing(d)['reviewing'], label='the review again')
    assert writing(d)['review'] == '', writing(d)['review']
    k('pulls', 'decide', 'approve'); k('pulls', 'submit'); sent('the review without words')
    said = hub.pages[14]['timeline'][-1][1]
    assert said['state'] == 'APPROVED' and said['body'] == '', said
    open_page(15)

    # --- GitHub says no: with its words, and what was written stays.
    hub.troubles['AddComment'] = (200, {}, {'data': {'done': None}, 'errors': [{'type': 'FORBIDDEN', 'message': 'Resource not accessible by personal access token'}]})
    k('pulls', 'post')
    d = settle(lambda d: d['active']['alert'], label='the reason')
    assert 'post the comment' in d['active']['alert'] and writing(d)['comment'] == 'Half a thought', d['active']['alert']
    k('dismiss')
    hub.troubles = {}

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
    snap('pulldrafts-loading', mode, composite=True)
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
    k('pulls', 'unfold', long); settle(); snap('pulldrafts-longtalk', mode)
    k('pulls', 'submit'); d = sent('the review')
    assert hub.pages[18]['pending'] is None and [hub.pages[18]['threads'][at]['comments'][-1]['state'] for at in (0, -1)] == ['SUBMITTED', 'SUBMITTED']
    hub.pulls.pop()
    k('pulls', 'decide', 'comment'); open_page(15)

    # --- The tab closes while the page is read again for a comment that was just posted: Kaern goes on, and the draft is gone.
    open_page(14)
    k('pulls', 'side', 'changes'); settle(lambda d: shown(d)['changes'] == 'ready', label='the notes again')
    notes_draft = file().replace('/15.json', '/14.json')
    k('pulls', 'write', 'new', 37, NOTES); k('pulls', 'written', 'The last one')
    until(lambda d: os.path.exists(notes_draft), label='its draft on disk')
    hold_at('pullPage')
    k('pulls', 'send', 'single'); until(lambda d: 'pullPage' in d['driver']['holding'], label='the page read again')
    k('close', 'powerlens'); until(lambda d: d['active'].get('name') != 'powerlens', label='the tab closed')
    k('release', 'pullPage'); sync()
    until(lambda d: not os.path.exists(notes_draft), label='the draft gone')

    quit_app()
    kept = json.load(open(file()))
    assert kept['comment'] == 'Half a thought' and kept['lines'][0]['text'] == 'And half of another', kept
    print('OK t_pulldrafts', mode)
finally:
    hub.hold.set(); hub.more.set()
    quit_app()
