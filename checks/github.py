"""A stand-in for GitHub's GraphQL API, for the checks: the app is started with -KaernGitHubAPI <address> and asks this
instead of GitHub. A check says what there is (`hub.pulls`), who is asking (`hub.viewer`) and what goes wrong
(`hub.trouble`), and reads what was asked (`hub.asked`).

    hub = GitHub('progresshans/powerlens')
    hub.pulls = [pull(15, 'fix: …', author='sungho-lee', asked=['progresshans']), …]
    launch_prepared(…, prepare=hub.prepare(remotes…), extra=hub.arguments)
"""
import http.server, json, threading, time

NAMES = {'progresshans': 'Han Hyeonjin', 'minji-park': 'Minji Park', 'sungho-lee': 'Sungho Lee', 'yuna-seo': 'Yuna Seo'}
BOTS = {'dependabot', 'review-bot'}


def ago(minutes):
    """`minutes` before now, as GitHub writes a time."""
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(time.time() - minutes * 60))


def pull(number, title, author='progresshans', head='feature/x', base='develop', fork=False, draft=False, state='OPEN', checks=None,
         asked=(), reviews=(), decision=None, opened=300, updated=120):
    """A pull request. `checks`: how many in each state ({'SUCCESS': 4}; None: no checks). `asked`: who is asked for a review
    ('?' is a team). `reviews`: 'login STATE'. `opened` and `updated`: minutes ago."""
    return dict(number=number, title=title, author=author, head=head, base=base, fork=fork, draft=draft, state=state, checks=checks,
                asked=list(asked), reviews=list(reviews), decision=decision, opened=ago(opened), updated=ago(updated))


class GitHub:
    def __init__(self, repository, viewer='progresshans', default='develop'):
        self.repository, self.viewer, self.default = repository, viewer, default
        self.pulls = []
        self.others = {}            # another repository's pull requests by its name
        self.tokens = {'ghp_check'}  # the tokens it takes
        self.trouble = None          # (status, headers, body) for every answer, or 'silence' (it hangs up)
        self.hold = threading.Event()
        self.hold.set()              # clear() makes answers wait, set() lets them go
        self.asked = []              # (query name, variables) in the order asked
        self.team = []               # numbers GitHub's search finds for your teams
        hub = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self): hub._answer(self)
            def do_GET(self): hub._answer(self)
            def log_message(self, *args): pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.address = 'http://127.0.0.1:%d/api/v3' % self.server.server_address[1]
        self.arguments = ['-KaernGitHubAPI', self.address]

    # --- answering

    def _answer(self, request):
        length = int(request.headers.get('Content-Length') or 0)
        body = json.loads(request.rfile.read(length) or b'{}')
        query = body.get('query', '')
        name = query.split('query ', 1)[1].split('(')[0].strip() if 'query ' in query else request.path.rsplit('/', 1)[-1]
        self.asked.append((name, body.get('variables') or {}))
        self.hold.wait(60)
        if self.trouble == 'silence':
            request.close_connection = True
            request.connection.close()
            return
        status, headers, answer = self.trouble or self._reply(request, name, body.get('variables') or {})
        data = answer.encode() if isinstance(answer, str) else json.dumps(answer).encode()
        try:
            request.send_response(status)
            for key, value in headers.items(): request.send_header(key, value)
            request.send_header('Content-Type', 'application/json')
            request.send_header('Content-Length', str(len(data)))
            request.end_headers()
            request.wfile.write(data)
        except OSError:
            pass  # the app stopped waiting

    def _reply(self, request, name, variables):
        token = (request.headers.get('Authorization') or '').removeprefix('Bearer ')
        if token not in self.tokens: return 401, {}, {'message': 'Bad credentials', 'status': '401'}
        if name == 'user': return 200, {}, {'login': self.viewer, 'name': NAMES.get(self.viewer), 'id': 1, 'email': None}
        viewer = {'login': self.viewer, 'name': NAMES.get(self.viewer)}
        if name == 'YourPullRequests':
            opened = [p for p in self.pulls if p['state'] == 'OPEN']
            waiting = [p for p in opened if self.viewer in p['asked'] or p['number'] in self.team]
            return 200, {}, {'data': {'viewer': viewer, 'yours': {'nodes': [self._row(p) for p in opened if p['author'] == self.viewer]},
                                      'waiting': {'nodes': [self._row(p) for p in waiting]}}}
        asked = variables['owner'] + '/' + variables['name']
        pulls = self.pulls if asked.lower() == self.repository.lower() else self.others.get(asked)
        if pulls is None:
            return 200, {}, {'data': {'viewer': viewer, 'repository': None}, 'errors': [
                {'type': 'NOT_FOUND', 'path': ['repository'], 'message': "Could not resolve to a Repository with the name '%s'." % asked}]}
        opened, closed = [p for p in pulls if p['state'] == 'OPEN'], [p for p in pulls if p['state'] != 'OPEN']
        if name == 'PullRequestPage':
            # The query's text says which: the variables are the same for both.
            some = closed if variables['count'] == 30 else opened
            return 200, {}, {'data': {'viewer': viewer, 'repository': {'pullRequests': self._page(some, variables)}}}
        return 200, {}, {'data': {'viewer': viewer, 'repository': {
            'nameWithOwner': asked, 'defaultBranchRef': {'name': self.default}, 'open': self._page(opened, variables),
            'closed': {'totalCount': len(closed)}}}}

    def _page(self, pulls, variables):
        pulls = sorted(pulls, key=lambda p: p['updated'], reverse=True)
        start = int(variables.get('after') or 0)
        end = start + variables['count']
        return {'totalCount': len(pulls), 'pageInfo': {'hasNextPage': end < len(pulls), 'endCursor': str(end)},
                'nodes': [self._row(p) for p in pulls[start:end]]}

    def _row(self, p):
        def person(login): return {'__typename': 'Bot' if login in BOTS else 'User', 'login': login, 'name': NAMES.get(login)}
        reviews = [dict(state=state, author=person(login)) for login, state in (r.split() for r in p['reviews'])]
        ended = None if p['state'] == 'OPEN' else p['updated']
        return {
            'number': p['number'], 'title': p['title'], 'url': 'https://github.com/%s/pull/%d' % (self.repository, p['number']),
            'state': p['state'], 'isDraft': p['draft'], 'createdAt': p['opened'], 'updatedAt': p['updated'], 'closedAt': ended,
            'mergedAt': ended if p['state'] == 'MERGED' else None, 'author': person(p['author']), 'viewerDidAuthor': p['author'] == self.viewer,
            'isCrossRepository': p['fork'], 'headRefName': p['head'], 'headRefOid': '%040x' % p['number'], 'baseRefName': p['base'],
            'headRepositoryOwner': {'login': p['author'] if p['fork'] else self.repository.split('/')[0]}, 'reviewDecision': p['decision'],
            'reviewRequests': {'nodes': [{'requestedReviewer': None if a == '?' else person(a)} for a in p['asked']]},
            'latestReviews': {'nodes': reviews}, 'latestOpinionatedReviews': {'nodes': [r for r in reviews if r['state'] != 'COMMENTED']},
            'statusCheckRollup': None if p['checks'] is None else {'contexts': {
                'checkRunCountsByState': [{'state': s, 'count': n} for s, n in p['checks'].items()], 'statusContextCountsByState': []}}}

    # --- what a check waits for

    def count(self, name):
        return sum(1 for asked, _ in self.asked if asked == name)


# What GitHub says when it doesn't answer the question.
def refusal(kind, message, headers=None, **extra):
    return 200, headers or {}, {'data': {'viewer': {'login': 'progresshans', 'name': None}, 'repository': None},
                                'errors': [dict(type=kind, path=['repository'], message=message, **extra)]}


NO_PERMISSION = refusal('FORBIDDEN', 'Resource not accessible by personal access token')
SIGN_ON = refusal('FORBIDDEN', 'Resource protected by organization SAML enforcement. You must grant your Personal Access token access to this organization.',
                  {'X-GitHub-SSO': 'required; url=https://github.com/orgs/acme/sso?authorization_request=A'}, extensions={'saml_failure': True})


def limit(minutes):
    """The hour's requests are used up for `minutes` more."""
    return 200, {'X-RateLimit-Remaining': '0', 'X-RateLimit-Reset': str(int(time.time() + minutes * 60))}, {
        'errors': [{'type': 'RATE_LIMITED', 'message': 'API rate limit exceeded for user ID 1.'}]}
