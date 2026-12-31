"""t_pulldrafts.py [light|dark] — what you wrote on a pull request and haven't sent (a stand-in answers for GitHub, github.py, and
does what it's asked).

It stays: when the page is left, when Kaern quits, without a connection, with its own repository when another one is chosen, and
under its lines when there are new commits. Nothing goes out twice when an answer got lost, and nothing goes out by itself."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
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

    # --- Thrown away or taken out of the review, and brought back when there are other commits already: they go along, too.
    def head_is(commit_, line_):
        g(made['notes_root'], 'push', '-q', '-f', 'origin', made[commit_] + ':refs/pull/14/head')
        hub.pages[14].update(head=made[commit_], files=changed(made['notes_root'], made['notes_base'], made[commit_]))
        k('pulls', 'reload'); settle(lambda d: shown(d)['changed'] == [line_] and shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='the commit ' + commit_)
    k('pulls', 'reload'); settle(lambda d: shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='the newest')
    hold_at('toast')
    k('pulls', 'write', 'new', 40, NOTES); k('pulls', 'written', 'Thrown away'); k('pulls', 'discardLines'); head_is('later', 'M %s +4 -2' % NOTES)
    k('pulls', 'bringBack'); d = settle(lambda d: writing(d)['lines'], label='brought back')
    assert writing(d)['lines'] == ['open RIGHT37 %s: Thrown away' % NOTES], writing(d)['lines']
    k('pulls', 'send', 'review'); sent('in the review, on its line'); assert told('AddPullRequestReviewThread')['line'] == 37, told('AddPullRequestReviewThread')
    k('pulls', 'takeOut', hub.pages[14]['threads'][-1]['comments'][0]['id']); sent('taken out of it'); head_is('newest', 'M %s +7 -2' % NOTES)
    k('pulls', 'bringBack'); d = settle(lambda d: writing(d)['lines'], label='brought back again')
    assert writing(d)['lines'] == ['draft RIGHT40 %s: Thrown away' % NOTES], writing(d)['lines']
    k('pulls', 'discardLines'); k('release', 'toast')

    # --- The base branch has some of its commits by now, and its own last one is the same: the old side's lines are counted in another
    # version. A comment goes along with its line, and on the file when that's gone.
    def base_is(commit_): hub.pages[14].update(base=made[commit_], files=changed(made['notes_root'], made[commit_], made['newest']))
    k('pulls', 'reload'); settle(lambda d: shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='the last commit')
    for line_, words in ((33, 'Moves with it'), (32, 'Is gone')): k('pulls', 'write', 'old', line_, NOTES); k('pulls', 'written', words)
    k('pulls', 'leaveLines'); base_is('later'); k('pulls', 'reload')
    d = settle(lambda d: shown(d)['changed'] == ['M %s +5 -2' % NOTES] and shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='another base')
    assert writing(d)['lines'] == ['draft LEFT35 %s: Moves with it' % NOTES, 'draft LEFT32 of %s %s: Is gone' % (made['notes_base'][:7], NOTES)], writing(d)['lines']
    k('pulls', 'resume'); k('pulls', 'send', 'review'); sent('on its line')
    assert (told('AddPullRequestReviewThread')['line'], told('AddPullRequestReviewThread')['side']) == (35, 'LEFT'), told('AddPullRequestReviewThread')
    k('pulls', 'resume'); k('pulls', 'send', 'review'); d = sent('on the file')
    assert told('AddPullRequestReviewThread')['subjectType'] == 'FILE' and writing(d)['lines'] == [], told('AddPullRequestReviewThread')
    # One that's taken out of the review and brought back is a draft like the others.
    k('pulls', 'write', 'old', 34, NOTES); k('pulls', 'written', 'Out and back'); k('pulls', 'send', 'review'); sent('in the review')
    k('pulls', 'takeOut', hub.pages[14]['threads'][-1]['comments'][0]['id']); sent('taken out'); k('pulls', 'bringBack')
    settle(lambda d: writing(d)['lines'] == ['draft LEFT34 %s: Out and back' % NOTES], label='a draft again')
    # Kaern asks before it sends one: the base may be another one since. A new line that's in the base by now isn't in the changes
    # anymore, and GitHub takes none there.
    k('pulls', 'write', 'new', 2, NOTES); k('pulls', 'written', 'In the base'); k('pulls', 'leaveLines')
    k('pulls', 'write', 'old', 35, NOTES); k('pulls', 'written', 'Before the base'); base_is('latest')
    k('pulls', 'send', 'review'); d = sent('on the file as well')
    assert told('AddPullRequestReviewThread')['body'] == 'Before the base' and told('AddPullRequestReviewThread').get('subjectType') == 'FILE', told('AddPullRequestReviewThread')
    assert writing(d)['lines'] == ['draft LEFT37 %s: Out and back' % NOTES, 'draft RIGHT2 of %s %s: In the base' % (made['newest'][:7], NOTES)], writing(d)['lines']
    k('pulls', 'resume'); k('pulls', 'discardLines')
    k('pulls', 'resume'); k('pulls', 'send', 'review'); d = sent('the new one, too')
    assert told('AddPullRequestReviewThread')['body'] == 'In the base' and told('AddPullRequestReviewThread').get('subjectType') == 'FILE' and writing(d)['lines'] == [], told('AddPullRequestReviewThread')

    # A base that can't be fetched: the old side's lines may be anywhere by now, and the new side's are where they were.
    hub.pages[14].update(base='ba5e' * 10)
    for side, line_, there in (('new', 34, 34), ('old', 34, None)):
        k('pulls', 'write', side, line_, NOTES); k('pulls', 'written', 'Without the base'); k('pulls', 'send', 'review'); d = sent('without the base: ' + side)
        assert told('AddPullRequestReviewThread').get('line') == there and writing(d)['lines'] == [] and not d['active']['alert'], (told('AddPullRequestReviewThread'), d['active']['alert'])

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
    # A single comment about the old side is asked about as well: on its line where that is now, and on the file when it's gone.
    base_is('later'); k('pulls', 'reload')
    settle(lambda d: shown(d)['changed'] == ['M %s +5 -2' % NOTES] and shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='the base from before')
    for line_, words, there, says in ((34, 'A single one', 37, 'Commented on NOTES.md, line 37'), (35, 'Another', None, 'Commented on the file: the lines changed since')):
        k('pulls', 'write', 'old', line_, NOTES); k('pulls', 'written', words); base_is('latest'); k('pulls', 'send', 'single')
        until(lambda d: toast(d) == says, label=says); d = sent('a single one: ' + words)
        said = told('AddPullRequestReview')['threads'][0] if there else told('AddPullRequestReviewThread')
        assert (said['body'], said.get('line'), said.get('side') if there else said['subjectType']) == (words, there, 'LEFT' if there else 'FILE') and writing(d)['lines'] == [], said
        base_is('later'); k('pulls', 'reload')
        settle(lambda d: shown(d)['changed'] == ['M %s +5 -2' % NOTES] and shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='and again')
    k('pulls', 'write', 'old', 35, NOTES); k('pulls', 'written', 'Its line is gone'); base_is('latest'); k('pulls', 'reload')
    settle(lambda d: shown(d)['changed'] == ['M %s +1 -1' % NOTES] and writing(d)['lines'][0].startswith('open LEFT35 of '), label='its box, under what is about the file')
    k('pulls', 'thread', hub.pages[14]['threads'][-1]['id']); settle(); snap('pulldrafts-base', mode); k('pulls', 'discardLines')
    open_page(15)

    # --- GitHub says no: with its words, and what was written stays.
    hub.troubles['AddComment'] = (200, {}, {'data': {'done': None}, 'errors': [{'type': 'FORBIDDEN', 'message': 'Resource not accessible by personal access token'}]})
    k('pulls', 'post')
    d = settle(lambda d: d['active']['alert'], label='the reason')
    assert 'post the comment' in d['active']['alert'] and writing(d)['comment'] == 'Half a thought', d['active']['alert']
    k('dismiss')
    hub.troubles = {}

    # --- All of the changes are gone (a force-push): what wasn't sent about them can still be had.
    open_page(14); k('pulls', 'side', 'changes'); settle(lambda d: shown(d)['changes'] == 'ready' and not shown(d)['reading'], label='the notes, once more')
    k('pulls', 'write', 'new', 37, NOTES); k('pulls', 'written', 'About nothing now'); k('pulls', 'leaveLines')
    was_page = dict(hub.pages[14]); hub.pages[14].update(head=was_page['base'], files=[]); k('pulls', 'reload')
    d = settle(lambda d: shown(d)['changes'] == 'ready' and not shown(d)['reading'] and shown(d)['changed'] == [], label='no changes')
    snap('pulldrafts-nothing', mode)
    assert len(d['driver']['frames'].get('strayDrafts', [])) == 4 and len(writing(d)['lines']) == 1, (d['driver']['frames'].keys(), writing(d)['lines'])
    hub.pages[14].update(was_page); k('pulls', 'reload'); settle(lambda d: shown(d)['changed'] != [] and not shown(d)['reading'], label='and back')
    k('pulls', 'discardLines'); open_page(15)

    # --- Thrown away, and brought back when something else was begun in its place: that isn't lost.
    hold_at('toast')
    mine, was = last('IssueComment')['id'], last('IssueComment')['body']
    for begin, words, cancel, kind, id_ in (('reply', 'answer', 'cancelReply', 'replies', a), ('edit', 'edited', 'cancelEdit', 'edits', mine)):
        k('pulls', begin, id_); k('pulls', words, id_, 'First'); k('pulls', cancel, id_)
        k('pulls', begin, id_); k('pulls', words, id_, 'Second'); k('pulls', 'bringBack')
        d = settle(); assert writing(d)[kind].get(id_) == 'Second\n\nFirst', (kind, writing(d)[kind])
        # (With nothing new in the box only the old words are in it.)
        k('pulls', cancel, id_); k('pulls', begin, id_); k('pulls', 'bringBack')
        d = settle(); assert writing(d)[kind].get(id_) == 'Second\n\nFirst', (kind, writing(d)[kind])
        k('pulls', cancel, id_)
    # Undo when another page is open already: it's there when you come back.
    k('pulls', 'reply', a); k('pulls', 'answer', a, 'Left behind'); k('pulls', 'cancelReply', a)
    open_page(16); k('pulls', 'bringBack'); d = open_page(15)
    assert writing(d)['replies'].get(a) == 'Left behind', writing(d)['replies']
    k('pulls', 'reply', a); k('pulls', 'cancelReply', a); k('release', 'toast')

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
    quit_app()
