"""t_pullmany.py [light|dark] — lists of pull requests that are longer than one answer from GitHub, open and closed ones (a stand-in
answers, github.py), and a review that a team of yours is asked for.

Yours and the ones waiting on you are there without Load More, each once, and their number is GitHub's when there are more than are
read. A refresh keeps what Load More brought, also meanwhile, and knows what was opened again."""
import os, sys
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()

launch_prepared(mode, prepare=on_github(token='ghp_check'), extra=hub.arguments)
try:
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    k('resize', '1577', '978'); k('pulls', 'list')
    settle(lambda d: pulls(d)['stage'] == 'ready' and pulls(d)['counts'] == {'all': 5, 'mine': 1, 'review': 1}, label='the list')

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
    # (Chosen while the list is read again: they come once, and stay when that's done.)
    hub.first.clear(); before = hub.count('PullRequestPage')
    k('pulls', 'refresh'); k('pulls', 'closed', 'on')
    until(lambda d: len(numbers(d)) == 30 and pulls(d)['closedMore'] and pulls(d)['reading'], label='a page of closed ones during a refresh')
    hub.first.set(); d = settle(lambda d: not pulls(d)['reading'], label='the refresh done')
    assert len(numbers(d)) == 30 and hub.count('PullRequestPage') == before + 1, (len(numbers(d)), hub.count('PullRequestPage') - before)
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
    snap('pullmany-review', mode)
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
    print('OK t_pullmany', mode)
finally:
    hub.first.set()
    quit_app()
