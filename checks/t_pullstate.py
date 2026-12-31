"""t_pullstate.py [light|dark] — where the pull requests come from (a stand-in answers for GitHub, github.py): signing in and
out, what GitHub refuses, no connection, and when Kaern asks again.

Signed out, GitHub hears nothing, and the section and the page say what signing in is for. Signing in with the sheet's token
brings the list. A list that was read stays through a lost connection, the hour's limit and an expired sign-in, under a line
that says from when it is; one the account may not open (anymore) goes. What can't be read is asked for once, not over and over.
The list is kept on disk for the next launch, and signing out takes it from there. A push asks again. A fork can show its own
pull requests or the original's. More open than one page: yours and the ones waiting on you are all there."""
import datetime, json, os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
hub.others['someone/powerlens'] = [pull(2, 'try: a darker menu bar icon', 'someone', 'try/darker-icon', checks=None)]


def problem(d): return pulls(d)['problem'].split('(')[0]
def notice(d): return pulls(d)['notice'] or {}
def folder(): return session()[:-len('.json')] + '.pull-requests'
def kept(): return sorted(os.path.relpath(os.path.join(at, f), folder()) for at, _, files in os.walk(folder()) for f in files)


def make_older(minutes):
    """The kept list becomes one from `minutes` ago."""
    path = os.path.join(folder(), kept()[0])
    with open(path) as f: entry = json.load(f)
    entry['readAt'] = (datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(minutes=minutes)).strftime('%Y-%m-%dT%H:%M:%SZ')
    with open(path, 'w') as f: json.dump(entry, f)


launch_prepared(mode, prepare=on_github(), extra=hub.arguments)
try:
    # --- Signed out.
    show_tab('powerlens')
    k('resize', '1577', '978'); k('pulls', 'list')
    d = settle(lambda d: pulls(d)['stage'] == 'signedOut' and pulls(d)['source'] == REPOSITORY, label='the signed-out page')
    print('signed out:', notice(d))
    assert notice(d)['actions'] == ['Sign In…'] and pulls(d)['counts']['all'] == -1 and hub.asked == []
    snap('pullstate-signedout', mode)

    # A token GitHub doesn't take says so in the sheet; the right one brings the list, and the sheet goes.
    k('pulls', 'signIn')
    until(lambda d: pulls(d)['sheet'], label='the sign-in sheet')
    k('pulls', 'token', 'ghp_wrong')
    until(lambda d: hub.count('user') == 1, label='the token asked about'); settle()
    snap('pullstate-sheet', mode, composite=True)
    d = full_dump()
    assert pulls(d)['sheet'] and pulls(d)['accounts'] == [] and hub.count('PullRequests') == 0
    k('pulls', 'token', 'ghp_check')
    d = settle(lambda d: pulls(d)['stage'] == 'ready' and not pulls(d)['sheet'], label='signed in')
    assert pulls(d)['accounts'] == ['github.com/progresshans'] and pulls(d)['counts']['all'] == 5
    assert [n for n, _ in hub.asked] == ['user', 'user', 'PullRequests'], hub.asked
    until(lambda d: kept() == ['github.com/progresshans/progresshans/powerlens.json'], label='the list on disk')

    # --- The list stays through what doesn't say anything about it.
    hub.trouble = 'silence'
    k('pulls', 'refresh')
    d = settle(lambda d: problem(d) == 'unreachable', label='no answer')
    print('no answer:', notice(d)['title'])
    assert pulls(d)['stage'] == 'ready' and len(pulls(d)['rows']) == 5 and notice(d)['actions'] == ['Try Again']
    snap('pullstate-away', mode)
    hub.trouble = github.limit(minutes=30)
    k('pulls', 'refresh')
    d = settle(lambda d: problem(d) == 'limit', label='the hour\'s limit')
    print('limit:', notice(d)['short'])
    assert pulls(d)['stage'] == 'ready' and notice(d)['actions'] == []
    snap('pullstate-limit', mode)
    # Until it ends, coming back to Kaern doesn't ask again.
    asked = len(hub.asked)
    k('pulls', 'front'); sync(); settle()
    assert len(hub.asked) == asked, 'asked while the limit lasts: %s' % hub.asked[asked:]
    hub.trouble = 401, {}, {'message': 'Bad credentials'}
    k('pulls', 'refresh')
    d = settle(lambda d: problem(d) == 'signInTurnedDown', label='an expired sign-in')
    assert pulls(d)['stage'] == 'ready' and notice(d)['actions'] == ['Sign In Again…']
    snap('pullstate-expired', mode)
    # Offline without having asked: the same line.
    hub.trouble = None
    k('pulls', 'refresh'); settle(lambda d: problem(d) == '' and notice(d) == {}, label='the answer again')
    k('pulls', 'online', 'off')
    d = until(lambda d: notice(d).get('title', '').endswith('offline'), label='offline')
    snap('pullstate-offline', mode)
    k('pulls', 'online', 'on')
    until(lambda d: notice(d) == {}, label='online again')

    # Coming to the front asks when the last answer was a refusal, and not when the list is fresh.
    asked = len(hub.asked)
    k('pulls', 'front'); sync(); settle()
    assert len(hub.asked) == asked, 'a fresh list is read again'

    # --- The closed ones can't be read: they're asked for once, not for as long as there's no answer, and come with the next read.
    def asked_since(n): return sorted(name for name, _ in hub.asked[n:])
    k('pulls', 'list')
    hub.trouble = 'silence'
    asked = len(hub.asked)
    k('pulls', 'closed', 'on')
    d = settle(lambda d: problem(d) == 'unreachable', label='no closed ones')
    snap('pullstate-closed', mode)
    assert asked_since(asked) == ['PullRequestPage'] and pulls(d)['rows'] == [], '%d requests: %s' % (len(hub.asked) - asked, hub.asked[asked:][:3])
    hub.trouble = None
    k('pulls', 'refresh')
    settle(lambda d: problem(d) == '' and numbers(d) == [12, 10, 9], label='the closed ones with the next read')
    # The hour's limit: once as well, and by itself when it's over.
    k('pulls', 'closed', 'off'); k('pulls', 'refresh'); settle(lambda d: len(numbers(d)) == 5, label='the open ones')
    hub.trouble = github.limit(minutes=4 / 60)
    asked = len(hub.asked)
    k('pulls', 'closed', 'on')
    until(lambda d: problem(d) == 'limit', label='the limit for the closed ones')
    hub.trouble = None
    assert asked_since(asked) == ['PullRequestPage'], hub.asked[asked:]
    settle(lambda d: problem(d) == '' and numbers(d) == [12, 10, 9], label='the closed ones once the limit is over')
    assert asked_since(asked) == ['PullRequestPage', 'PullRequestPage', 'PullRequests'], hub.asked[asked:]
    # With nothing open they show without being chosen.
    k('pulls', 'closed', 'off'); k('pulls', 'leave')
    hub.pulls = [p for p in board() if p['state'] != 'OPEN']
    k('pulls', 'refresh'); settle(lambda d: pulls(d)['counts']['all'] == 0, label='nothing open')
    hub.trouble = 'silence'
    asked = len(hub.asked)
    k('pulls', 'list')
    d = settle(lambda d: problem(d) == 'unreachable', label='nothing open, and no closed ones')
    snap('pullstate-recent', mode)
    assert asked_since(asked) == ['PullRequestPage'] and pulls(d)['recentlyClosed'] == [], hub.asked[asked:]
    hub.trouble, hub.pulls = None, board()
    k('pulls', 'refresh'); settle(lambda d: problem(d) == '' and len(numbers(d)) == 5, label='open ones again')

    # --- A push: GitHub's checks start, so it's asked again.
    asked = hub.count('PullRequests')
    hub.pulls[3]['checks'] = {'QUEUED': 4}
    k('push')
    d = settle(lambda d: hub.count('PullRequests') == asked + 1 and row(d, 13)['checks'] == '0 of 4 done', label='the read after a push')
    print('after a push: #13', row(d, 13)['checks'], row(d, 13)['standing'])
    assert row(d, 13)['standing'] == 'draft', row(d, 13)

    # --- More open than one page: the rest comes with Load More, and yours and the ones waiting on you are there already.
    hub.pulls = [pull(1000 + n, 'change %d' % n, 'yuna-seo', 'change/%d' % n, updated=10 + n) for n in range(60)]
    hub.pulls += [pull(7, 'mine, long ago', 'progresshans', 'old/mine', updated=9000), pull(8, 'yours to review', 'yuna-seo', 'old/review', asked=['?'], updated=9500)]
    hub.team = [8]
    k('pulls', 'refresh')
    d = settle(lambda d: pulls(d)['counts'] == {'all': 62, 'mine': 1, 'review': 1}, label='62 open')
    assert len(pulls(d)['rows']) == 50 and pulls(d)['more'] and hub.count('YourPullRequests') == 1
    k('pulls', 'filter', 'review'); until(lambda d: numbers(d) == [8], label='the one your team is asked about')
    # (Load More while they're read again: what it brought is still there after.)
    k('pulls', 'filter', 'all'); hub.first.clear()
    k('pulls', 'refresh'); k('pulls', 'more')
    until(lambda d: len(pulls(d)['rows']) == 62 and pulls(d)['reading'], label='Load More during a refresh')
    hub.first.set()
    d = settle(lambda d: not pulls(d)['reading'], label='the refresh')
    assert len(pulls(d)['rows']) == 62 and not pulls(d)['more'], len(pulls(d)['rows'])
    assert pulls(d)['counts'] == {'all': 62, 'mine': 1, 'review': 1}, 'each of them once: %s' % pulls(d)['counts']
    k('pulls', 'refresh')
    d = settle(lambda d: len(pulls(d)['rows']) == 62 and not pulls(d)['reading'], label='a refresh keeping what was loaded')
    assert pulls(d)['counts'] == {'all': 62, 'mine': 1, 'review': 1}, 'each of them once: %s' % pulls(d)['counts']
    # Two pages of closed ones, and one of the second page is opened again on GitHub: it isn't there anymore after a refresh.
    hub.pulls = board() + [pull(500 + n, 'old %d' % n, 'yuna-seo', 'old/%d' % n, state='CLOSED', updated=100000 + n) for n in range(40)]
    k('pulls', 'refresh'); settle(lambda d: pulls(d)['counts']['all'] == 5, label='five open')
    k('pulls', 'closed', 'on'); settle(lambda d: len(numbers(d)) == 30 and pulls(d)['closedMore'], label='a page of closed ones')
    k('pulls', 'more'); settle(lambda d: len(numbers(d)) == 43 and not pulls(d)['closedMore'], label='all of them')
    hub.pulls[-1]['state'] = 'OPEN'
    k('pulls', 'refresh'); d = settle(lambda d: pulls(d)['counts']['all'] == 6, label='opened again')
    assert len(numbers(d)) == 42 and 539 not in numbers(d) and pulls(d)['closedCounts']['all'] == 42, len(numbers(d))
    k('pulls', 'closed', 'off')
    # Asked as the last of many: it waits on you all the same.
    hub.pulls, hub.team = board(), []
    hub.pulls[0]['asked'] = ['person-%d' % n for n in range(30)] + ['progresshans']
    k('pulls', 'refresh'); settle(lambda d: pulls(d)['counts'] == {'all': 5, 'mine': 1, 'review': 2}, label='asked as the last of many')
    # More of them wait on you than are searched for: how many, and the way to the others.
    hub.pulls = [pull(1000 + n, 'change %d' % n, 'yuna-seo', 'change/%d' % n, asked=['progresshans'] if n > 50 else [], updated=10 + n) for n in range(95)]
    k('pulls', 'refresh'); d = settle(lambda d: pulls(d)['counts'] == {'all': 95, 'mine': 0, 'review': 44}, label='44 wait on you')
    k('pulls', 'filter', 'review'); until(lambda d: len(pulls(d)['rows']) == 30, label='the last updated of them')
    snap('pullstate-many', mode)
    k('pulls', 'filter', 'all'); k('pulls', 'more')
    settle(lambda d: len(pulls(d)['rows']) == 95 and pulls(d)['counts']['review'] == 44, label='all of them, each once')
    # Asked through a team: only the list knows that it's one of yours. It stays under Review when the page is read, and goes
    # once you've reviewed.
    hub.pulls = board()
    hub.pulls[2]['asked'], hub.pulls[2]['reviews'], hub.team = ['?'], [], []
    k('pulls', 'refresh'); settle(lambda d: row(d, 14)['review'] == 'waitingForReview', label='some team is asked')
    open_page(14); open_page(15); k('pulls', 'list')
    hub.team = [14]
    k('pulls', 'refresh'); settle(lambda d: pulls(d)['counts']['review'] == 2 and row(d, 14)['review'] == 'waitingOnYou', label='it is yours')
    before = len(hub.asked)
    d = open_page(14)
    assert len(hub.asked) == before and pulls(d)['page']['review'] == 'waitingOnYou', 'a page from a moment ago knows it as well: %s' % pulls(d)['page']['review']
    assert pulls(d)['counts']['review'] == 2 and shown(d)['stand'][0] == 'Waiting for the checks', (pulls(d)['counts'], shown(d)['stand'])
    hub.pulls[2]['checks'] = {'SUCCESS': 4}
    k('pulls', 'reload'); settle(lambda d: shown(d)['stand'][0] == 'Waiting on your review' and pulls(d)['counts']['review'] == 2, label='the page says so, too')
    k('pulls', 'summary', 'Fine by me.'); k('pulls', 'submit')
    settle(lambda d: pulls(d)['counts']['review'] == 1 and hub.pulls[2]['asked'] == [], label='reviewed')
    hub.pulls, hub.team = board(), []
    k('pulls', 'list'); k('pulls', 'refresh'); settle(lambda d: pulls(d)['counts'] == {'all': 5, 'mine': 1, 'review': 1}, label='the usual ones')

    # --- The next launch shows the kept list, from a while ago, before GitHub answers.
    quit_app()
    make_older(minutes=20)
    hub.hold.clear()
    start_app(mode, hub.arguments, columns=False)   # (not relaunch(), which waits until nothing is read anymore)
    d = until(lambda d: d['active'].get('name') == 'powerlens' and pulls(d)['stage'] == 'ready' and pulls(d)['reading'], seconds=60,
              label='the kept list while GitHub is asked')
    assert pulls(d)['counts']['all'] == 5 and pulls(d)['sidebar'] == [16, 15, 14, 13, 11]
    hub.pulls = [p for p in board() if p['number'] != 16]
    hub.hold.set()
    d = settle(lambda d: pulls(d)['sidebar'] == [15, 14, 13, 11], label='GitHub\'s answer')

    # --- A fork: the original's pull requests first; its own are a choice away, and the choice is kept.
    g(PL, 'remote', 'add', 'mine', 'git@github.com:someone/powerlens.git')
    d = settle(lambda d: pulls(d)['sources'] == [REPOSITORY, 'someone/powerlens'], label='two repositories')
    assert pulls(d)['source'] == REPOSITORY
    k('pulls', 'choose', 'someone/powerlens')
    d = settle(lambda d: pulls(d)['source'] == 'someone/powerlens' and pulls(d)['sidebar'] == [2], label='the fork\'s own')
    k('pulls', 'list'); snap('pullstate-fork', mode)
    k('pulls', 'choose', REPOSITORY)
    d = settle(lambda d: pulls(d)['source'] == REPOSITORY and pulls(d)['sidebar'] == [15, 14, 13, 11])

    # The same name on another server is another repository, and is called by its server, too.
    keep_token('ghp_check', host='github.example.com')
    k('fakeAccount', 'progresshans', 'github.example.com', 'Han', 'Hyeonjin')
    g(PL, 'remote', 'add', 'work', 'https://github.example.com/%s.git' % REPOSITORY)
    settle(lambda d: pulls(d)['sources'] == [REPOSITORY + ' · github.com', 'someone/powerlens', REPOSITORY + ' · github.example.com'], label='two servers')
    k('pulls', 'choose', 'github.example.com/' + REPOSITORY)
    settle(lambda d: pulls(d)['host'] == 'github.example.com' and pulls(d)['stage'] == 'ready', label='the one on the other server')
    snap('pullstate-servers', mode)
    k('pulls', 'choose', 'github.com/' + REPOSITORY)
    settle(lambda d: pulls(d)['host'] == 'github.com' and pulls(d)['stage'] == 'ready', label='the usual one')
    g(PL, 'remote', 'remove', 'work'); settle(lambda d: len(pulls(d)['sources']) == 2, label='one server')

    # --- A sign-in that ends while something is sent: the page says so, and goes on once you've signed in again.
    open_page(15)
    hub.troubles['AddComment'] = 401, {}, {'message': 'Bad credentials'}
    k('pulls', 'comment', 'Hello'); k('pulls', 'post')
    d = settle(lambda d: shown(d)['problem'] == 'signInTurnedDown', label='turned down')
    assert problem(d) == '' and shown(d)['writing']['note'] == 'Stays as a draft until you sign in again', (problem(d), shown(d)['writing']['note'])
    hub.troubles = {}
    k('pulls', 'signIn'); until(lambda d: pulls(d)['sheet'], label='the sign-in sheet again')
    k('pulls', 'token', 'ghp_check')
    d = settle(lambda d: not pulls(d)['sheet'] and shown(d)['problem'] == '', label='signed in again')
    k('pulls', 'post'); settle(lambda d: shown(d)['writing']['comment'] == '' and hub.count('AddComment') == 2, label='the comment sent')
    k('pulls', 'list')

    # --- What the account may not open (anymore) goes, from the screen, the branches and the disk.
    d = settle(lambda d: pulls(d)['byBranch'].get('feature/restore-automatic-alpha', '').startswith('13 '), label='a branch with its pull request')
    for name, answer, kind in (('permission', github.NO_PERMISSION, 'noPermission'), ('signon', github.SIGN_ON, 'singleSignOn')):
        hub.trouble = answer
        k('pulls', 'refresh')
        d = settle(lambda d: problem(d) == kind, label=kind)
        print(kind + ':', notice(d)['title'], notice(d)['actions'])
        assert pulls(d)['stage'].startswith('refused') and pulls(d)['rows'] == [] and pulls(d)['counts']['all'] == -1 and pulls(d)['byBranch'] == {}, pulls(d)['byBranch']
        snap('pullstate-' + name, mode)
    until(lambda d: 'github.com/progresshans/progresshans/powerlens.json' not in kept(), label='the list gone from the disk')
    # Set right on GitHub meanwhile: coming back to Kaern looks again.
    hub.trouble = None
    k('pulls', 'front')
    d = settle(lambda d: pulls(d)['stage'] == 'ready' and 'feature/restore-automatic-alpha' in pulls(d)['byBranch'], label='permission given')

    # --- Signing out takes everything that account could see.
    until(lambda d: len(kept()) >= 3 and all(any(f.startswith(host + '/') for f in kept()) for host in ('github.com', 'github.example.com')), label='what was read, on disk')
    k('pulls', 'signOut', 'progresshans')
    d = settle(lambda d: pulls(d)['stage'] == 'signedOut', label='signed out')
    until(lambda d: kept() == [], label='nothing left on disk')
    assert pulls(d)['counts']['all'] == -1 and pulls(d)['rows'] == []

    # --- No remote on GitHub anymore: no section, and the page is left.
    k('pulls', 'list'); settle(lambda d: d['active']['phase4']['screen'] == 'pullRequests')
    for name in ('origin', 'mine'): g(PL, 'remote', 'remove', name)
    settle(lambda d: pulls(d)['source'] == '' and d['active']['phase4']['screen'] == '', label='the section gone')
finally:
    hub.hold.set(); hub.first.set()
    quit_app()
print('PULLSTATE OK')
