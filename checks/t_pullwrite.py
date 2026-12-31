"""t_pullwrite.py [light|dark] — writing on a pull request (a stand-in answers for GitHub, github.py, and does what it's asked).

Comments, answers, resolving, reactions, changing and deleting what's yours, comments on lines and on files, right away or in a
review, the review itself, viewed files, asking for reviews, checks that run again, a draft that's ready. What was sent shows at
once and is what GitHub has. What wasn't sent stays: when the page is left, when Kaern quits, without a connection, and with its
own repository when another one is chosen. Nothing goes out twice when an answer got lost, and nothing goes out by itself."""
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


def many():
    made.update(board_page(hub))
    hub.pages[13] = page(body='Alpha builds stopped when the tag filter changed.', checks=[check('build'), check('test', conclusion='FAILURE', run=77), check('lint')],
                         files=[], head=git('rev-parse', 'HEAD'), base=git('rev-parse', 'develop'))


launch_prepared(mode, prepare=on_ssh(then=many), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='the list')
    d = open_page(15)
    a, b, c = shown(d)['threads']

    # --- A comment, typed with the keyboard: Korean goes in as it's put together, and ⌘↩ sends all of it.
    k('pulls', 'quote', last('IssueComment')['id'])
    d = settle(lambda d: writing(d)['typing'], label='the quote in the box')
    assert writing(d)['typing'].startswith('> @progresshans only the tracker changed') and writing(d)['typing'].endswith('.\n\n'), repr(writing(d)['typing'])
    k('pulls', 'type', 'Sure,')
    k('pulls', 'mark', '좋')
    d = settle(lambda d: writing(d)['marking'], label='a syllable that is not finished')
    assert writing(d)['typing'].endswith('Sure,좋') and writing(d)['comment'] == writing(d)['typing'], 'the draft has it already: %r' % writing(d)['comment']
    k('press', 'return', 'command')
    d = sent('the comment')
    assert last('IssueComment')['body'].endswith('Sure,좋') and last('IssueComment')['author'] == 'progresshans', last('IssueComment')
    assert writing(d)['comment'] == '' and writing(d)['typing'] == '' and not writing(d)['marking'], 'the box is empty, and nothing comes after: %s' % writing(d)
    assert shown(d)['entries'][-1].startswith('comment progresshans: > @progresshans') and shown(d)['comments'] == 9, shown(d)['entries'][-1]
    assert hub.count('AddComment') == 1

    # --- An answer, and Resolve. Esc keeps what's written, Cancel throws it away and can be taken back.
    k('pulls', 'reply', a)
    settle(lambda d: writing(d)['typing'] == '', label='the box for an answer')
    k('pulls', 'type', 'On purpose, yes.')
    k('press', 'escape')
    d = settle(lambda d: writing(d)['replying'] == '', label='Esc')
    assert writing(d)['replies'] == {a: 'On purpose, yes.'} and shown(d)['number'] == 15, 'Esc leaves the box, not the page'
    k('pulls', 'cancelReply', a)
    d = settle(lambda d: a not in writing(d)['replies'], label='Cancel')
    k('pulls', 'bringBack')
    d = settle(lambda d: writing(d)['replies'].get(a) == 'On purpose, yes.', label='brought back')
    k('pulls', 'sendReply', a)
    d = sent('the answer')
    assert PAGE()['threads'][0]['comments'][-1]['body'] == 'On purpose, yes.' and '%s %s RIGHT%d open 3' % (a, TRACKER, made['tracker']) in writing(d)['threads'], writing(d)['threads']
    k('pulls', 'resolve', a, 'on')
    d = sent('resolved')
    assert PAGE()['threads'][0]['resolved'] == 'progresshans' and shown(d)['unresolved'] == 1, shown(d)['unresolved']
    k('pulls', 'resolve', a, 'off')
    d = sent('open again')
    assert PAGE()['threads'][0]['resolved'] is None and shown(d)['unresolved'] == 2

    # --- Reactions: added, taken back.
    theirs = [i for i in comments(d) if 'sungho-lee' in comments(d)[i] and i.startswith('IC')][0]
    k('pulls', 'react', theirs, 'ROCKET')
    d = sent('a reaction')
    assert '[ROCKET1*]' in comments(d)[theirs], comments(d)[theirs]
    k('pulls', 'react', theirs, 'ROCKET')
    d = sent('taken back')
    assert 'ROCKET' not in comments(d)[theirs] and hub.count('RemoveReaction') == 1

    # --- What the menu has: more on yours than on others'.
    ITEMS = os.path.join(RUN_DIR, 'items.json')
    def items(comment):
        if os.path.exists(ITEMS): os.remove(ITEMS)
        k('menuItems', ITEMS, 'comment', comment); sync()
        return [i['title'] for i in json.load(open(ITEMS)) if i.get('title')]
    mine = last('IssueComment')['id']
    assert items(theirs) == ['React', 'Quote Reply', 'Copy Link'], items(theirs)
    assert items(mine) == ['React', 'Quote Reply', 'Copy Link', 'Edit', 'Delete…'], items(mine)

    # --- Yours can be changed, and deleted after a question.
    k('menuRun', 'comment', mine, '|', 'Edit')
    d = settle(lambda d: mine in writing(d)['edits'] and writing(d)['typing'], label='the box to change it')
    k('press', 'escape')
    settle(lambda d: mine not in writing(d)['edits'], label='nothing was changed: Esc closes it')
    k('pulls', 'edit', mine)
    k('pulls', 'edited', mine, 'Sure, I’ll take it.')
    until(lambda d: writing(d)['typing'] == 'Sure, I’ll take it.', label='the box again, with the keyboard')
    k('press', 'escape')
    d = settle(lambda d: writing(d)['edits'].get(mine) == 'Sure, I’ll take it.', label='with changes in it, it stays')
    k('pulls', 'update', mine)
    d = sent('changed')
    assert last('IssueComment')['body'] == 'Sure, I’ll take it.' and ' edited: Sure' in comments(d)[mine] and mine not in writing(d)['edits'], comments(d)[mine]
    k('pulls', 'delete', mine)
    d = settle(lambda d: d['active']['confirmation'], label='the question')
    assert hub.count('DeleteIssueComment') == 0
    k('confirm')
    d = settle(lambda d: mine not in comments(d), label='deleted')
    assert all(e[1]['id'] != mine for e in PAGE()['timeline'])

    # --- Lines: one, several with ⇧, across a gap not. The "+" is there under the pointer.
    k('pulls', 'side', 'changes')
    settle(lambda d: shown(d)['changes'] == 'ready', label='the changes')
    k('diff', 'unified')
    k('pulls', 'plus', 'new', made['tracker'] + 1, TRACKER)
    d = settle(lambda d: d['driver']['frames'].get('plus'), label='the +')
    x, y, w, h = d['driver']['frames']['plus']
    k('click', x + w / 2, y + h / 2)
    d = settle(lambda d: writing(d)['composing'], label='the box under the line')
    line = made['tracker'] + 1
    assert writing(d)['lines'] == ['open RIGHT%d %s: ' % (line, TRACKER)] and writing(d)['typing'] == '', writing(d)
    k('pulls', 'plus', 'new', line + 3, TRACKER)
    d = settle(lambda d: d['driver']['frames'].get('plus') and d['driver']['frames']['plus'][1] > y, label='another +')
    x, y, w, h = d['driver']['frames']['plus']
    k('click', x + w / 2, y + h / 2, 1, 'shift')
    d = settle(lambda d: writing(d)['lines'] == ['open RIGHT%d-%d %s: ' % (line, line + 3, TRACKER)], label='⇧: the lines up to there')
    k('pulls', 'type', 'Could this be a method of its own?')
    k('pulls', 'plus', 'new', '0', TRACKER)
    snap('pullwrite-lines', mode)
    k('pulls', 'write', 'new', made['constant'], TRACKER)
    d = settle(lambda d: len(writing(d)['lines']) == 2 and writing(d)['typing'] == '', label='another line: the first one stays as a draft')
    assert writing(d)['lines'][0].startswith('draft RIGHT%d-%d' % (line, line + 3)), writing(d)['lines']
    k('press', 'escape')
    d = settle(lambda d: len(writing(d)['lines']) == 1 and not writing(d)['composing'], label='an empty box leaves nothing')
    k('pulls', 'extend', 'new', made['constant'], TRACKER)
    k('pulls', 'leaveLines')

    # --- A single comment goes out by itself, as one request about the commit it was written on.
    k('pulls', 'resume')
    settle(lambda d: writing(d)['composing'], label='the draft again')
    k('pulls', 'send', 'single')
    d = sent('a single comment')
    begun = [v['input'] for n, v in hub.asked if n == 'AddPullRequestReview'][-1]
    assert begun['event'] == 'COMMENT' and begun['commitOID'] == made['head'] and begun['threads'] == [
        {'path': TRACKER, 'body': 'Could this be a method of its own?', 'line': line + 3, 'side': 'RIGHT', 'startLine': line, 'startSide': 'RIGHT'}], begun
    assert writing(d)['lines'] == [] and any(' RIGHT%d-%d open 1' % (line, line + 3) in t for t in writing(d)['threads']), writing(d)

    # --- A review: begun on a line, more added to it, an answer too. Only you see them until it's submitted.
    k('pulls', 'write', 'new', '18', TRACKER)
    k('pulls', 'written', 'Why is this final?')
    settle(lambda d: writing(d)['typing'] == 'Why is this final?', label='it is in the box, which has the keyboard')
    k('press', 'return', 'command')
    d = sent('the review is begun')
    assert PAGE()['pending'] and writing(d)['pending'] and shown(d)['comments'] == 10, 'a pending comment is not counted: %s' % shown(d)['comments']
    k('pulls', 'write', 'new', '0', MARKER)
    k('pulls', 'written', 'Small and clear.')
    k('pulls', 'send', 'review')
    d = sent('a comment on a file')
    k('pulls', 'reply', c)
    k('pulls', 'answer', c, 'It does now.')
    k('pulls', 'sendReply', c)
    d = sent('an answer in the review')
    assert [p.split(' ', 1)[1] for p in writing(d)['pending']] == ['It does now.', 'Why is this final?', 'Small and clear.'], writing(d)['pending']
    assert hub.count('AddPullRequestReviewThread') == 1 and PAGE()['threads'][-1]['on_file']
    k('pulls', 'review', 'on')
    settle(lambda d: writing(d)['reviewing'], label='the review')
    snap('pullwrite-review', mode, composite=True)
    # One is taken out, and brought back as a draft where it was.
    k('pulls', 'takeOut', PAGE()['threads'][-2]['comments'][0]['id'])
    d = settle(lambda d: len(writing(d)['pending']) == 2, label='taken out')
    k('pulls', 'bringBack')
    d = settle(lambda d: writing(d)['lines'] == ['draft RIGHT18 %s: Why is this final?' % TRACKER], label='a draft again')
    k('pulls', 'discardLines')
    # An answer comes back under one that was begun there meanwhile.
    said = next(p.split(' ')[0] for p in writing(d)['pending'] if p.endswith('It does now.'))
    k('pulls', 'takeOut', next(t for t in PAGE()['threads'] if t['id'] == said)['comments'][-1]['id'])
    until(lambda d: len(writing(d)['pending']) == 1, label='the answer taken out')
    k('pulls', 'reply', c); k('pulls', 'answer', c, 'And one more.'); k('pulls', 'bringBack')
    until(lambda d: writing(d)['replies'].get(c) == 'And one more.\n\nIt does now.', label='both of them')
    k('pulls', 'sendReply', c); sent('the answer again')
    # GitHub wants a reason with Request Changes only when there are no comments: these have some.
    k('pulls', 'decide', 'approve')
    k('pulls', 'summary', 'Reads well.')
    k('pulls', 'submit')
    d = sent('the review')
    assert last('PullRequestReview')['state'] == 'APPROVED' and last('PullRequestReview')['body'] == 'Reads well.' and PAGE()['pending'] is None
    assert not writing(d)['reviewing'] and writing(d)['pending'] == [] and shown(d)['side'] == 'conversation', 'it shows in the conversation'
    assert 'progresshans approved' in writing(d)['reviewers'] and shown(d)['stand'][0] == 'Ready to merge' and row(d, 15)['review'] == 'approved', shown(d)['stand']
    snap('pullwrite-approved', mode)

    # --- Files: viewed ones fold and the next one comes up. All of them: the way to the review.
    k('pulls', 'file', TRACKER)
    settle(lambda d: shown(d)['file'] == TRACKER, label='the first file')
    k('pulls', 'viewed', TRACKER)
    d = sent('viewed')
    d = settle(lambda d: shown(d)['file'] == MARKER, label='the next one')
    assert shown(d)['folded'] == [TRACKER] and [f['viewed'] for f in PAGE()['files']] == ['VIEWED', 'UNVIEWED', 'UNVIEWED']
    k('pulls', 'viewedFolder', os.path.dirname(MARKER) + '/')
    d = sent('a folder')
    assert [f['viewed'] for f in PAGE()['files']] == ['VIEWED', 'VIEWED', 'UNVIEWED']
    k('pulls', 'viewed', TRACKER)
    d = sent('not viewed')
    assert PAGE()['files'][0]['viewed'] == 'UNVIEWED' and hub.count('UnmarkFilesAsViewed') == 1

    # --- Switched again before GitHub answered: it ends up with what shows, however fast the clicks come.
    def told(first, *more, says=None):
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
    is_viewed = lambda d: [' viewed ' in f for f in shown(d)['files']]
    on_github = lambda: [f['viewed'] == 'VIEWED' for f in PAGE()['files']]
    d, asked = told(('viewed', TRACKER), ('viewed', TRACKER))
    assert asked == ['MarkFilesAsViewed', 'UnmarkFilesAsViewed'] and is_viewed(d) == on_github() == [False, True, False], (asked, is_viewed(d), on_github())
    d, asked = told(('viewed', TRACKER), ('viewed', TRACKER), ('viewed', TRACKER))
    assert asked == ['MarkFilesAsViewed'] and is_viewed(d) == on_github() == [True, True, False], (asked, is_viewed(d), on_github())
    # Others meanwhile go out together after it.
    d, asked = told(('viewed', TRACKER), ('viewed', MARKER), ('viewed', RECOVERY), ('viewed', TRACKER))
    assert is_viewed(d) == on_github() == [True, False, True] and len(asked) == 3, (asked, is_viewed(d), on_github())
    k('pulls', 'viewed', TRACKER); k('pulls', 'viewed', RECOVERY); k('pulls', 'viewed', MARKER)
    d = sent('as it was')
    assert is_viewed(d) == on_github() == [False, True, False], (is_viewed(d), on_github())
    # A conversation, and the reactions to one comment.
    unresolved = shown(d)['unresolved']
    d, asked = told(('resolve', a, 'on'), ('resolve', a, 'off'))
    assert asked == ['ResolveReviewThread', 'UnresolveReviewThread'] and PAGE()['threads'][0]['resolved'] is None, asked
    assert shown(d)['unresolved'] == unresolved, (shown(d)['unresolved'], unresolved)
    d, asked = told(('react', theirs, 'ROCKET'), ('react', theirs, 'HEART'), ('react', theirs, 'ROCKET'))
    assert sorted(asked) == ['AddReaction', 'AddReaction', 'RemoveReaction'] and '[HEART1*]' in comments(d)[theirs], (asked, comments(d)[theirs])
    k('pulls', 'react', theirs, 'HEART'); sent('no reaction')
    # GitHub takes the first, and can't be reached for the second: what shows is what it has.
    hub.troubles['UnresolveReviewThread'] = 'silence'
    d, _ = told(('resolve', a, 'on'), ('resolve', a, 'off'), says='Couldn’t open the conversation again')
    assert PAGE()['threads'][0]['resolved'] == 'progresshans' and shown(d)['unresolved'] == unresolved - 1, (shown(d)['unresolved'], unresolved)
    hub.troubles = {}
    k('pulls', 'reload'); settle(lambda d: writing(d)['note'] == '', label='GitHub answers again')
    k('pulls', 'resolve', a, 'off'); sent('open again')
    hub.troubles['MarkFilesAsViewed'] = 'silence'
    d, _ = told(('viewed', TRACKER), ('viewed', RECOVERY), says='Couldn’t mark the files as viewed')
    assert is_viewed(d) == on_github() == [False, True, False], (is_viewed(d), on_github())
    hub.troubles = {}
    k('pulls', 'reload'); settle(lambda d: writing(d)['note'] == '', label='GitHub answers once more')

    # --- Asking for reviews, again, and taking a request back.
    k('pulls', 'asking', 'on')
    settle(lambda d: 'yuna-seo' in writing(d)['people'], label='who can be asked')
    snap('pullwrite-ask', mode, composite=True)
    k('pulls', 'ask', 'yuna-seo')
    d = sent('asked')
    assert hub.pulls[1]['asked'] == ['yuna-seo'] and 'yuna-seo requested' in writing(d)['reviewers'], writing(d)['reviewers']
    k('pulls', 'ask', 'minji-park')
    sent('asked again')
    k('pulls', 'unask', 'yuna-seo')
    d = sent('taken back')
    assert hub.pulls[1]['asked'] == ['minji-park'] and 'minji-park requested' in writing(d)['reviewers'], writing(d)['reviewers']
    k('pulls', 'asking', 'off')

    # --- What isn't sent stays: here, on another page, after a restart. Without an answer it's not sent twice.
    hub.troubles['AddComment'] = 'silence'
    k('pulls', 'comment', 'This stays\\nuntil it can go.')
    k('pulls', 'post')
    d = settle(lambda d: writing(d)['note'], label='no answer')
    assert writing(d)['comment'] == 'This stays\nuntil it can go.' and writing(d)['note'] == 'Stays as a draft until GitHub answers' and shown(d)['notice'].startswith('Couldn’t reach'), writing(d)['note']
    snap('pullwrite-away', mode)
    k('pulls', 'post')
    settle()
    assert hub.count('AddComment') == 2, 'nothing goes out while GitHub can’t be asked'
    hub.troubles['AddComment'] = 'lost'
    k('pulls', 'reload')
    settle(lambda d: writing(d)['note'] == '', label='GitHub answers again')
    assert hub.count('AddComment') == 2, 'nothing goes out by itself'
    k('pulls', 'post')
    d = settle(lambda d: writing(d)['note'], label='it was sent, and the answer got lost')
    hub.troubles = {}
    k('pulls', 'reload')
    d = settle(lambda d: writing(d)['note'] == '' and writing(d)['comment'] == '', label='GitHub has it: the draft goes')
    assert sum(1 for kind, e in PAGE()['timeline'] if kind == 'IssueComment' and e['body'].startswith('This stays')) == 1
    k('pulls', 'comment', 'Half a thought')
    k('pulls', 'side', 'changes')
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

    # --- GitHub says no: with its words, and what was written stays.
    hub.troubles['AddComment'] = (200, {}, {'data': {'done': None}, 'errors': [{'type': 'FORBIDDEN', 'message': 'Resource not accessible by personal access token'}]})
    k('pulls', 'post')
    d = settle(lambda d: d['active']['alert'], label='the reason')
    assert 'post the comment' in d['active']['alert'] and writing(d)['comment'] == 'Half a thought', d['active']['alert']
    k('dismiss')
    hub.troubles = {}

    # --- Your own: no approving it. A draft becomes ready, failed checks run again.
    d = open_page(13)
    assert not writing(d)['canReview'] and not writing(d)['canMark'] and writing(d)['failedRuns'] == [77], writing(d)
    k('pulls', 'rerun')
    d = sent('the checks run again')
    assert PAGE and hub.pages[13]['checks'][1]['status'] == 'QUEUED' and hub.count('rerun-failed-jobs') == 1 and writing(d)['failedRuns'] == [], writing(d)['failedRuns']
    assert shown(d)['stand'][0] == 'Draft'
    k('pulls', 'ready')
    d = sent('ready')
    assert not hub.pulls[3]['draft'] and shown(d)['stand'][0] != 'Draft', shown(d)['stand']

    quit_app()
    kept = json.load(open(file()))
    assert kept['comment'] == 'Half a thought' and kept['lines'][0]['text'] == 'And half of another', kept
    print('OK t_pullwrite', mode)
finally:
    quit_app()
