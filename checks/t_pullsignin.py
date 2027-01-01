"""t_pullsignin.py [light|dark] — signing in to GitHub in the browser (a stand-in plays GitHub and the browser, signins.py).

Signed out there are two ways in: the browser, and a token. While the browser is open the list's place, the sidebar and the
sign-in sheet all wait, can open the page again and can be cancelled. What comes back is taken only when it's the answer to
this sign-in. Then the pull requests are there, and git, which Kaern starts, fetches and pushes over HTTPS with the same
sign-in, while git's own helpers hear nothing of it. A token that ends gets its next one before it's used; two Kaerns on
one Mac share the sign-in. One that GitHub took back says so, an organization that hasn't approved Kaern leads to where that's
asked, and signing out ends the token on GitHub."""
import base64, json, os, sys, threading
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *
mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
gitHub = hub.signins


def browser(d): return d['pulls']['browser']
def notice(d): return pulls(d)['notice']
def beside(name): return session()[:-len('.json')] + name
def kept():
    """The sign-ins on disk: a test instance's Keychain."""
    path = beside('.sign-ins.json')
    if not os.path.exists(path): return {}
    with open(path) as f: return {account: json.loads(base64.b64decode(data)) for account, data in json.load(f).items()}
def helpers():
    """What git's own credential helper was given."""
    path = beside('.credentials')
    return open(path).read() if os.path.exists(path) else ''


def sign_in(label='signed in'):
    k('pulls', 'browser')
    d = until(lambda d: browser(d)['waiting'], label='waiting for the browser')
    count = browser(d)['count']
    k('pulls', 'callback', gitHub.agree(browser(d)['page']))
    return settle(lambda d: browser(d)['count'] == count + 1 and pulls(d)['stage'] == 'ready' and not pulls(d)['reading'], label=label)


launch_prepared(mode, prepare=on_server(hub), extra=hub.arguments + gitHub.arguments)
try:
    # --- Two ways in.
    show_tab('powerlens')
    k('resize', '1577', '978'); k('pulls', 'list')
    d = settle(lambda d: pulls(d)['stage'] == 'signedOut' and pulls(d)['source'] == REPOSITORY, label='the signed-out page')
    print('signed out:', notice(d))
    assert notice(d)['actions'] == ['Sign In with Browser…', 'Use a Token…'] and hub.asked == []
    snap('signin-out', mode)

    # --- Waiting, from the page: the page again, another way in, and Cancel.
    k('pulls', 'browser')
    d = settle(lambda d: browser(d)['waiting'], label='waiting for the browser')
    print('waiting:', notice(d))
    assert notice(d)['title'] == 'Waiting for GitHub…' and notice(d)['actions'] == ['Open the Page Again', 'Cancel']
    page = browser(d)['page']
    snap('signin-waiting', mode, turning=True)
    k('pulls', 'browser', 'again'); d = settle()
    assert browser(d)['page'] == page, 'the same sign-in goes on'
    k('pulls', 'signIn')
    until(lambda d: pulls(d)['sheet'], label='the sign-in sheet')
    snap('signin-sheet-waiting', mode, composite=True, turning=True)
    k('pulls', 'browser', 'cancel')
    d = settle(lambda d: not browser(d)['waiting'], label='cancelled')
    assert notice(d)['actions'][0] == 'Sign In with Browser…' and browser(d)['failure'] == ''
    snap('signin-sheet', mode, composite=True)
    k('pulls', 'signIn', 'off')
    until(lambda d: not pulls(d)['sheet'], label='the sheet closed')
    # What was asked for before the cancel is nobody's anymore.
    k('pulls', 'callback', gitHub.agree(page)); d = settle()
    assert not browser(d)['waiting'] and pulls(d)['accounts'] == [] and hub.asked == []

    # Cancel while GitHub says who it is: nothing is said about that, the token it gave is over, and another one can be begun at once.
    answer = threading.Event(); hub.troubles['user'] = lambda: (answer.wait(30), None)[1]
    k('pulls', 'browser'); d = until(lambda d: browser(d)['waiting'], label='waiting once more')
    k('pulls', 'callback', gitHub.agree(browser(d)['page'])); until(lambda d: hub.count('user') == 1, label='asked who it is')
    k('pulls', 'browser', 'cancel'); k('pulls', 'browser')
    until(lambda d: gitHub.revoked == gitHub.given, label='the token is over')
    d = settle(); assert browser(d)['waiting'] and browser(d)['failure'] == '', browser(d)
    k('pulls', 'browser', 'cancel'); d = settle(lambda d: not browser(d)['waiting'], label='cancelled again')
    assert browser(d)['failure'] == '' and pulls(d)['accounts'] == [] == list(kept()), browser(d)
    answer.set(); hub.troubles = {}

    # --- What isn't the answer to this sign-in, and turning Kaern down on GitHub.
    for change, says in (({'state': 'other'}, 'What came back wasn’t the answer to this sign-in. Try again.'),
                         ({'code': None, 'error': 'access_denied', 'error_description': 'The user has denied your application access.'},
                          'You cancelled on GitHub’s page, so Kaern isn’t signed in.'),
                         ({'code': 'made-up'}, 'GitHub didn’t sign you in: The code passed is incorrect or expired.')):
        k('pulls', 'browser')
        d = until(lambda d: browser(d)['waiting'], label='waiting again')
        k('pulls', 'callback', gitHub.agree(browser(d)['page'], change))
        d = settle(lambda d: not browser(d)['waiting'], label='turned down')
        assert browser(d)['failure'] == says and pulls(d)['accounts'] == [], browser(d)
    snap('signin-failed', mode)

    # --- Signed in, with a token that lasts eight hours.
    gitHub.lasts = 28800
    d = sign_in()
    print('signed in:', pulls(d)['accounts'], 'asked', [n for n, _ in hub.asked][-3:], 'kept', list(kept()))
    assert d['active']['toast']['message'] == 'Signed in as progresshans' and browser(d)['failure'] == ''
    assert pulls(d)['accounts'] == ['github.com/progresshans'] == list(kept()) and browser(d)['accounts'] == ['progresshans']
    assert pulls(d)['counts']['all'] == 5 and kept()['github.com/progresshans']['access'] == gitHub.given[-1]
    snap('signin-in', mode, toast=True)

    # --- git, too: fetching and pushing over HTTPS ask Kaern, and git's own helper isn't told.
    k('fetch')
    d = settle(lambda d: ('fetch', gitHub.given[-1], 200) in gitHub.gits, label='fetched with the sign-in')
    assert not d['active'].get('alert'), d['active']['alert']
    k('push')
    d = settle(lambda d: ('push', gitHub.given[-1], 200) in gitHub.gits and not d['active']['activity'], label='pushed with the sign-in')
    print('git:', gitHub.gits[-4:], 'toast', d['active']['toast'])
    assert not d['active'].get('alert') and helpers() == '', helpers()

    # A remote with somebody else's name in its address isn't Kaern's to answer: git's own helper has that one.
    root, address = os.path.join(SAMPLES, 'powerlens'), hub.address.removesuffix('/api/v3').removeprefix('http://')
    with open(beside('.credentials'), 'a') as f: f.write('http://minji-park:ghp_minji@%s\n' % address.replace(':', '%3a'))
    hub.tokens.add('ghp_minji')
    g(root, 'remote', 'set-url', 'origin', 'http://minji-park@%s/%s.git' % (address, REPOSITORY))
    k('fetch')
    d = settle(lambda d: gitHub.gits[-1] == ('fetch', 'ghp_minji', 200) and not d['active']['activity'], label='fetched with git\'s own sign-in')
    assert not d['active'].get('alert') and helpers().count('\n') == 1, helpers()
    g(root, 'remote', 'set-url', 'origin', 'http://%s/%s.git' % (address, REPOSITORY))

    # --- The accounts, where it can be managed.
    k('settings', 'Accounts')
    until(lambda d: window_open(d, 'Accounts'), label='the Settings window on Accounts')
    snap('signin-accounts', mode, window='Accounts')
    k('settings', 'close')
    until(lambda d: not window_open(d, 'Accounts'), label='the Settings window closed')

    # --- A token about to end: the next one comes before it's used, once for everybody who needs it.
    gitHub.lasts = 60
    d = sign_in('signed in again')
    ending, renewals = gitHub.given[-1], gitHub.renewals
    assert gitHub.revoked[1:] == [gitHub.given[-2]], 'the sign-in before is over: %s' % gitHub.revoked
    gitHub.lasts = 28800
    k('fetch'); k('pulls', 'refresh')
    d = settle(lambda d: gitHub.renewals > renewals and pulls(d)['problem'] == '' and not pulls(d)['reading'] and not d['active']['activity'], label='the next token')
    print('renewed:', gitHub.renewals - renewals, 'git', gitHub.gits[-2:])
    assert gitHub.given[-1] != ending and gitHub.gits[-1] == ('fetch', gitHub.given[-1], 200) and kept()['github.com/progresshans']['access'] == gitHub.given[-1]
    assert not d['active'].get('alert')
    k('pulls', 'refresh'); settle(lambda d: not pulls(d)['reading'])
    assert gitHub.renewals == renewals + 1, 'one is enough'
    # Signed in again while the next token is on its way: the new sign-in is the one that's kept.
    gitHub.renew.clear(); gitHub.lasts = 300; sign_in('one that ends soon'); asked = hub.asked.count(('access_token', 'refresh_token'))
    k('pulls', 'refresh'); until(lambda d: hub.asked.count(('access_token', 'refresh_token')) > asked, label='the next token on its way')
    gitHub.lasts = 28800; sign_in('signed in again'); newest = gitHub.given[-1]
    gitHub.renew.set(); k('pulls', 'refresh'); time.sleep(0.5)
    d = settle(lambda d: not pulls(d)['reading'], label='with the new sign-in')
    assert kept()['github.com/progresshans']['access'] == newest and kept()['github.com/progresshans']['refresh'] and pulls(d)['problem'] == '', pulls(d)['problem']
    renewals = gitHub.renewals - 1

    # GitHub ended it early (another Kaern got the next one and this one doesn't know yet, a clock that's wrong): what was turned
    # down goes out again with the next.
    hub.tokens.discard(gitHub.given[-1])
    k('pulls', 'refresh')
    d = settle(lambda d: gitHub.renewals == renewals + 2 and not pulls(d)['reading'], label='another token after a 401')
    assert pulls(d)['problem'] == '' and pulls(d)['stage'] == 'ready', pulls(d)['problem']
    hub.tokens.discard(gitHub.given[-1])
    k('fetch')
    settle(lambda d: gitHub.gits[-1][2] == 401 and not d['active']['activity'], label='git turned down')
    until(lambda d: d['active'].get('alert'), label='what git said')
    k('dismiss')
    k('fetch')
    d = settle(lambda d: gitHub.renewals == renewals + 3 and gitHub.gits[-1] == ('fetch', gitHub.given[-1], 200), label='git with another token')

    # --- An organization that hasn't approved Kaern.
    hub.trouble = 403, {}, {'message': 'Although you appear to have the correct authorization credentials, the `powerlens` organization has enabled OAuth App access restrictions, meaning that data access to third-parties is limited.'}
    k('pulls', 'refresh')
    d = settle(lambda d: 'organizationApproval' in pulls(d)['problem'], label='an organization without approval')
    print('organization:', notice(d))
    assert notice(d)['title'] == 'This organization hasn’t approved Kaern yet' and notice(d)['actions'] == ['Request Approval on GitHub…', 'Use a Token…']
    snap('signin-organization', mode)
    hub.trouble = None
    k('pulls', 'front')
    settle(lambda d: pulls(d)['problem'] == '' and pulls(d)['stage'] == 'ready', label='approved meanwhile')

    # --- Taken back on GitHub: the list from before stays, and signing in again is a click.
    gitHub.end(gitHub.given[-1])
    k('pulls', 'refresh')
    d = settle(lambda d: pulls(d)['problem'] == 'signInTurnedDown', label='a sign-in that was taken back')
    print('taken back:', notice(d))
    assert pulls(d)['stage'] == 'ready' and len(pulls(d)['rows']) == 5 and notice(d)['actions'] == ['Sign In Again…']
    snap('signin-over', mode)
    k('pulls', 'browser')
    d = settle(lambda d: browser(d)['waiting'], label='waiting over the list')
    snap('signin-over-waiting', mode, turning=True)
    k('pulls', 'callback', gitHub.agree(browser(d)['page']))
    d = settle(lambda d: not browser(d)['waiting'] and pulls(d)['problem'] == '' and not pulls(d)['reading'], label='signed in once more')

    # --- After a new start it's still there.
    quit_app()
    relaunch(mode, *hub.arguments, *gitHub.arguments)
    show_tab('powerlens')
    d = settle(lambda d: pulls(d)['stage'] == 'ready' and pulls(d)['readAt'] and not pulls(d)['reading'], label='the list after a new start')
    assert pulls(d)['problem'] == '' and browser(d)['accounts'] == ['progresshans']

    # --- Signed out: gone here and on GitHub, and git has its own helper again.
    last = gitHub.given[-1]
    k('pulls', 'signOut', 'progresshans')
    d = settle(lambda d: pulls(d)['stage'] == 'signedOut' and last in gitHub.revoked, label='signed out')
    assert kept() == {} and pulls(d)['accounts'] == []
    k('fetch')
    settle(lambda d: gitHub.gits[-1] == ('fetch', 'ghp_minji', 200) and not d['active']['activity'], label='git without the sign-in')
    print('OK t_pullsignin', mode)
finally:
    quit_app()
