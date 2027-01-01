"""t_pullpage.py [light|dark] — a pull request's page: reading it (a stand-in answers for GitHub, github.py).

A click opens it with its conversation in the center and what it is, its files and where it stands in the right panel. The
conversation has the description on its own and then what happened, with the threads under the reviews they came with, and
All · Unresolved · Mine over it. It's read in one go of three questions, and not again while it's fresh. What was opened stays
on disk: it shows without a connection, and says from when it is; one that was never opened says that. Comments that came
since are counted, with the way to them. A long conversation comes page by page. Pictures that didn't come are asked for again
when they may. Links to other pull requests of the repository open here."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
made = {}


def entries(d): return shown(d)['entries']


launch_prepared(mode, prepare=on_ssh(then=lambda: made.update(board_page(hub))), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='the list')
    before = len(hub.asked)

    # --- Open: a click on its row. Three questions at once, and git isn't asked for anything.
    fx, fy, fw, fh = target_frame('pull', '15')
    k('click', fx + 80, fy + fh / 2)
    d = settle(lambda d: shown(d) and shown(d)['has'], label='the page')
    p = shown(d)
    print('entries:', *entries(d), sep='\n  ')
    assert asked(hub, before) == PAGE_QUERIES, asked(hub, before)
    assert fetches() == [], 'reading a conversation fetches nothing: %s' % fetches()
    assert p['side'] == 'conversation' and p['title'].startswith('fix: keep shortfall') and p['comments'] == 8 and p['unresolved'] == 2
    a, b, c = p['threads']
    assert entries(d) == [
        'askedForReview sungho-lee', 'review minji-park commented [%s 2, %s 2, %s 2]' % (a, b, c), 'forcePushed sungho-lee',
        'commits sungho-lee %s %s' % (made['first'][:7], made['head'][:7]), 'checks All 4 checks passed',
        'review minji-park approved: Looks good. The new test reads well.',
        'comment sungho-lee: @progresshans only the tracker changed; the menu bar code is'], entries(d)
    assert p['stand'] == ['Waiting on your review', 'No conflicts with develop', ''], p['stand']
    assert [f.split(' +')[0] for f in p['files']] == ['M ' + TRACKER, 'M ' + MARKER, 'A ' + RECOVERY], p['files']
    assert [f.split(' ')[-1] for f in p['files']] == ['1/2', '1/1', '0/0'], 'unresolved and all conversations by file: %s' % p['files']
    assert 'panel' in frames(d), 'the page has its panel'
    snap('pullpage', mode)

    # --- All · Unresolved · Mine.
    k('pulls', 'show', 'unresolved')
    d = until(lambda d: shown(d)['filter'] == 'unresolved', label='Unresolved')
    assert entries(d) == ['review minji-park commented [%s 2, %s 2]' % (a, c)], 'the open ones without the resolved one: %s' % entries(d)
    k('pulls', 'show', 'mine')
    d = until(lambda d: shown(d)['filter'] == 'mine', label='Mine')
    assert entries(d) == [], entries(d)
    snap('pullpage-mine', mode)
    k('pulls', 'show', 'all')

    # --- Links: another pull request of this repository opens here, its page on GitHub otherwise, and an address to write to in the
    # mail app.
    k('pulls', 'link', 'https://github.com/%s/pull/14' % REPOSITORY)
    d = settle(lambda d: shown(d) and shown(d)['number'] == 14 and shown(d)['has'], label='a link to #14')
    assert shown(d)['stand'][0] == 'Waiting for the checks', shown(d)['stand']
    assert shown(d)['standMark'] == 'running'
    n = len(opened(d))
    others = ['https://github.com/%s/pull/14#discussion_r1' % REPOSITORY, 'https://github.com/acme/other/pull/3', 'https://example.com/a', 'mailto:minji@example.com']
    for address in others: k('pulls', 'link', address)
    d = until(lambda d: len(opened(d)) == n + len(others), label='the other links')
    assert [o.split(' ', 1)[1] for o in opened(d)[n:]] == others

    # --- Back to the list and in again: it's there at once, and GitHub isn't asked again within the minute.
    k('press', 'escape')
    d = settle(lambda d: d['active']['phase4']['screen'] == 'pullRequests', label='Esc going back to the list')
    before = len(hub.asked)
    d = open_page(15)
    assert asked(hub, before) == [], 'read again after a moment: %s' % asked(hub, before)
    assert shown(d)['new'] == 0

    # --- Where the others stand.
    stands = {}
    for number, page_ in ((16, page()), (13, page(checks=[check('build'), check('flow', conclusion='FAILURE')])), (11, page(mergeable='CONFLICTING', status='DIRTY')),
                          (10, page(merged_as='ab12cd3' + '0' * 33, merged_by='progresshans', has_branch=False)), (12, page())):
        hub.pages[number] = page_
        d = open_page(number)
        stands[number] = shown(d)['stand']
    print('stands:', stands)
    assert stands == {16: ['Ready to merge', 'No conflicts with develop', 'merge'], 13: ['Draft', '2 commits aren’t pushed yet', ''],
                      11: ['Conflicts with develop', 'They have to be resolved before it can go in', 'mergeBase'],
                      10: ['Merged into develop', 'as ab12cd3 · its branch is gone from GitHub', ''],
                      12: ['Closed without merging', 'feature/intel-builds is still there', '']}, stands

    # --- One of its checks failed, and GitHub couldn't list them this time: what the row says of them counts, and it's not ready.
    hub.pulls[0]['checks'] = {'SUCCESS': 3, 'FAILURE': 1}; hub.pages[16]['checks_fail'] = True
    open_page(16); k('pulls', 'reload')
    d = settle(lambda d: not shown(d)['reading'] and shown(d)['stand'][0] != 'Ready to merge', label='a failing check')
    assert shown(d)['stand'][0] == 'A check is failing', shown(d)['stand']
    snap('pullpage-nochecks', mode)
    # With neither an aggregate nor a list, a failed query isn't confirmation that there are no checks.
    hub.pulls[0]['checks'] = None
    before = hub.count('PullRequestDetails')
    k('pulls', 'reload')
    d = settle(lambda d: hub.count('PullRequestDetails') > before and not shown(d)['reading'], label='unknown checks')
    unavailable = ['Checks unavailable', 'Verify on GitHub', 'onGitHub']
    assert shown(d)['stand'] == unavailable and shown(d)['standMark'] == 'waiting', shown(d)['stand']
    # Permission won't change by waiting. No spinner or merge action, even on an approved PR
    # or one of your own that doesn't require a review.
    hub.pages[16]['checks_fail'] = 'forbidden'
    original = hub.pulls[0]
    for pr in (original, dict(original, author=hub.viewer, reviews=[], decision=None)):
        hub.pulls[0] = pr
        before = hub.count('PullRequestDetails')
        k('pulls', 'reload')
        d = settle(lambda d: hub.count('PullRequestDetails') > before and not shown(d)['reading'], label='token without check access')
        assert shown(d)['stand'] == unavailable and shown(d)['standMark'] == 'waiting', shown(d)['stand']
        assert shown(d)['review'] == ('approved' if pr is original else 'noReviews'), shown(d)['review']
    snap('pullpage-unavailable', mode)
    hub.pulls[0] = original
    hub.pages[16]['checks_fail'] = False
    k('pulls', 'reload')
    settle(lambda d: shown(d)['stand'][0] == 'Ready to merge', label='explicitly no checks')
    hub.pulls[0]['checks'] = {'SUCCESS': 4}
    k('pulls', 'reload'); settle(lambda d: shown(d)['stand'][0] == 'Ready to merge', label='all of them passed')

    # --- GitHub is still working out whether it can be merged: asked again a little later, by itself.
    hub.pages[16]['mergeable'] = hub.pages[16]['status'] = 'UNKNOWN'
    open_page(16)
    k('pulls', 'reload')
    until(lambda d: shown(d)['stand'][1] == 'Checking for conflicts with develop…', label='not known yet')
    hub.pages[16].update(mergeable='MERGEABLE', status='CLEAN')
    until(lambda d: shown(d)['stand'][1] == 'No conflicts with develop', seconds=12, label='asked again by itself')

    # --- Merged on GitHub meanwhile: the list is read again for that, once, also when it can't be.
    hub.troubles['PullRequests'] = 503, {}, 'Busy'
    hub.pulls[0]['state'] = 'MERGED'
    before = len(hub.asked)
    k('pulls', 'reload')
    settle(lambda d: shown(d)['state'] == 'merged' and pulls(d)['problem'].startswith('failed'), label='#16 merged')
    assert asked(hub, before) == sorted(PAGE_QUERIES + ['PullRequests']), '%d requests' % (len(hub.asked) - before)
    hub.troubles = {}
    k('pulls', 'refresh'); settle(lambda d: 16 not in pulls(d)['sidebar'], label='gone from the open ones')

    # --- Pictures that didn't come: a plate with their words, and another try with the next read, when the Mac is online again and
    # when the page opens. One that isn't there at all isn't asked for again.
    def pictures(d): return shown(d)['pictures'], hub.count('away.svg'), hub.count('gone.svg')
    hub.troubles.update({'away.svg': (503, {}, 'Busy'), 'gone.svg': (404, {}, 'Not Found')})
    hub.pages[9] = page(timeline=[comment('minji-park', '<p>Before: <img src="{0}/away.svg" alt="the markers before"> and after: <img src="{0}/gone.svg" alt="the markers after"></p>'.format(hub.address), 5)])
    open_page(9)
    until(lambda d: pictures(d) == (['! away.svg'], 1, 1), label='no pictures')
    snap('pullpage-nopictures', mode)
    k('pulls', 'reload')
    until(lambda d: pictures(d) == (['! away.svg'], 2, 1), label='another try with the next read')
    k('pulls', 'online', 'off'); k('pulls', 'online', 'on')
    until(lambda d: pictures(d) == (['! away.svg'], 3, 1), label='another try once the Mac is online again')
    hub.troubles['away.svg'] = 200, {}, '<svg xmlns="http://www.w3.org/2000/svg" width="160" height="80"><rect width="160" height="80" rx="8" fill="#2f6fdb"/></svg>'
    k('pulls', 'list'); open_page(9)
    until(lambda d: pictures(d) == (['away.svg'], 4, 1), label='there, when the page opens again')
    snap('pullpage-pictures', mode)
    # More of them than stay from page to page (a long list of badges): each is asked for once, and once more after another page.
    badge = '<svg xmlns="http://www.w3.org/2000/svg" width="60" height="20"><rect width="60" height="20" rx="4" fill="#2f6fdb"/></svg>'
    names = ['badge%d.svg' % i for i in range(230)]
    hub.troubles = {name: (200, {}, badge) for name in names}
    hub.pages[9] = page(body='<p>%s</p>' % ' '.join('<img src="%s/%s" alt="a badge">' % (hub.address, name) for name in names))
    def badges(d): return len([p for p in shown(d)['pictures'] if p in names]), len([n for n, _ in hub.asked if n in names])
    k('pulls', 'reload'); until(lambda d: badges(d)[0] == 230, label='all of the badges')
    time.sleep(0.5); d = settle(); assert badges(d)[1] == 230, badges(d)
    open_page(15); k('pulls', 'open', '9'); until(lambda d: shown(d)['number'] == 9 and badges(d)[0] == 230, label='all of them again')
    time.sleep(0.5); d = settle(); assert badges(d)[1] <= 260, badges(d)
    hub.troubles = {}

    # --- A long one: the first pages show while the rest comes, and nothing is there twice.
    many = [comment('minji-park', 'Comment %d' % i, 5000 - i) for i in range(230)]
    hub.pages[14] = page(timeline=many, checks=[], files=[file('Sources/F%03d.swift' % i, 1, 0) for i in range(130)])
    before = len(hub.asked)
    k('pulls', 'open', '14'); k('pulls', 'reload')
    d = settle(lambda d: shown(d)['number'] == 14 and not shown(d)['partial'] and shown(d)['comments'] == 230, label='all of the long one')
    assert len(shown(d)['files']) == 130 and len(entries(d)) == 230 and entries(d)[-1] == 'comment minji-park: Comment 229'
    assert asked(hub, before) == sorted(PAGE_QUERIES + ['PullRequestTimeline', 'PullRequestTimeline', 'PullRequestFiles']), asked(hub, before)
    # One that's opened for the first time can be written on while the rest of it still comes.
    hub.pulls.append(pull(18, 'feat: a long talk', 'minji-park', 'feature/long-talk', opened=90, updated=1))
    hub.pages[18] = page(timeline=[comment('minji-park', 'Comment %d' % i, 900 - i) for i in range(130)])
    hub.more.clear()
    k('pulls', 'open', '18')
    until(lambda d: shown(d) and shown(d)['number'] == 18 and shown(d)['has'] and shown(d)['partial'], label='its beginning')
    k('pulls', 'comment', 'Before the end'); k('pulls', 'post')
    d = until(lambda d: hub.count('AddComment') == 1 and not shown(d)['writing']['sending'], label='a comment on it')
    assert shown(d)['problem'] == '' and shown(d)['writing']['comment'] == '', shown(d)['problem']
    hub.more.set()
    d = settle(lambda d: not shown(d)['partial'] and shown(d)['comments'] == 131, label='all of it, with the comment')
    assert entries(d)[-1] == 'comment progresshans: Before the end', entries(d)[-1]
    hub.pulls.pop()
finally:
    hub.more.set()
    quit_app()

# --- Another day, and at first GitHub says nothing at all.
hub.trouble = 'silence'
try:
    start_app(mode, hub.arguments)
    wait_launched()
    show_tab('powerlens')
    until(lambda d: pulls(d)['stage'] == 'ready', label='the list from the disk')
    k('pulls', 'refresh')
    until(lambda d: pulls(d)['problem'] == 'unreachable', label='GitHub saying nothing')
    # What was opened is there, from when it was read; what never was says so.
    k('pulls', 'open', '15'); k('pulls', 'reload')
    d = until(lambda d: shown(d) and shown(d)['has'] and shown(d)['problem'] == 'unreachable', label='#15 from the disk')
    assert shown(d)['comments'] == 8 and shown(d)['notice'] == 'Couldn’t reach github.com', shown(d)['notice']
    snap('pullpage-offline', mode)
    k('pulls', 'filter', 'all')
    hub.pulls.append(pull(17, 'docs: a new page', 'minji-park', 'docs/page', opened=3, updated=2))
    hub.trouble = None
    k('pulls', 'refresh')
    until(lambda d: 17 in pulls(d)['sidebar'], label='#17 in the list')
    hub.trouble = 'silence'
    k('pulls', 'open', '17')
    d = until(lambda d: shown(d)['number'] == 17 and shown(d)['problem'] == 'unreachable', label='#17, never opened')
    assert not shown(d)['has']
    snap('pullpage-never', mode)

    # --- GitHub answers again: what's new since is counted, others' only.
    hub.pages[15]['timeline'] += [comment('minji-park', 'One more thing: could you add the hub to the tests?', 1), comment('progresshans', 'Mine is no news to me.', 1),
                                  review('sungho-lee', 'COMMENTED', '', 0)]
    hub.pages[15]['threads'].append(thread(MARKER, 12, [text('sungho-lee', 'And this could be private(set).', 0, 'PRRC')], review=hub.pages[15]['timeline'][-1][1]['id'],
                                           hunk='@@ -7,3 +7,4 @@\n+    var confirmations = 1'))
    hub.trouble = None
    k('pulls', 'open', '15'); k('pulls', 'reload')
    d = settle(lambda d: shown(d)['number'] == 15 and shown(d)['comments'] == 11 and shown(d)['problem'] == '', label='#15 read again')
    print('new:', shown(d)['new'], entries(d)[-3:])
    assert shown(d)['new'] == 2 and not shown(d)['seenNew'], 'two by others: %s' % shown(d)['new']
    snap('pullpage-new', mode)
    k('pulls', 'new')
    until(lambda d: shown(d)['seenNew'], label='the way to what is new')
    snap('pullpage-newseen', mode)
    k('pulls', 'list'); d = open_page(15)
    assert shown(d)['new'] == 0, 'seen once, it is not new the next time'

    # Signing out takes it away.
    k('pulls', 'signOut', 'progresshans')
    d = settle(lambda d: pulls(d)['stage'] == 'signedOut', label='signed out')
    assert shown(d) is None and d['active']['phase4']['screen'] == 'pullRequests'
    folder = session()[:-len('.json')] + '.pull-requests'
    until(lambda d: not any(files for _, _, files in os.walk(folder)), label='nothing left on disk')
finally:
    quit_app()
print('PULLPAGE OK')
