"""A stand-in for GitHub's GraphQL API, for the checks: the app is started with -KaernGitHubAPI <address> and asks this
instead of GitHub. A check says what there is (`hub.pulls`), who is asking (`hub.viewer`) and what goes wrong
(`hub.trouble`), and reads what was asked (`hub.asked`).

    hub = GitHub('progresshans/powerlens')
    hub.pulls = [pull(15, 'fix: …', author='sungho-lee', asked=['progresshans']), …]
    launch_prepared(…, prepare=hub.prepare(remotes…), extra=hub.arguments)
"""
import contextlib, http.server, json, re, threading, time, urllib.parse
import pullwrites, signins
from pullpages import check, html, page

NAMES = {'progresshans': 'Han Hyeonjin', 'minji-park': 'Minji Park', 'sungho-lee': 'Sungho Lee', 'yuna-seo': 'Yuna Seo'}
BOTS = {'dependabot', 'review-bot'}


def ago(minutes):
    """`minutes` before now, as GitHub writes a time (one that is written already stays)."""
    if isinstance(minutes, str): return minutes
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
        self.pages = {}             # what is on a pull request's page, by its number (pullpages.page)
        self.others = {}            # another repository's pull requests by its name
        self.tokens = {'ghp_check'}  # the tokens it takes
        self.trouble = None          # (status, headers, body) for every answer, or 'silence' (it hangs up)
        self.troubles = {}           # the same for one kind of question by its name; 'lost': it's done, and the answer never comes;
                                     # a function: it says which, each time (and may wait)
        self.people = ['minji-park', 'sungho-lee', 'yuna-seo']  # who else can be asked for reviews
        self.writer = pullwrites.Writer(self)
        self.hold = threading.Event()
        self.hold.set()              # clear() makes answers wait, set() lets them go
        self.more = threading.Event()
        self.more.set()              # the same for what comes after a first page only
        self.first = threading.Event()
        self.first.set()             # and for the list's own question
        self.delayed = {}            # a single reply held after it was made, while later requests go through
        self.asked = []              # (query name, variables) in the order asked
        self.team = []               # numbers GitHub's search finds for your teams
        self.now = threading.local() # the question that is being answered
        hub = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self): hub._answer(self)
            def do_GET(self): hub._answer(self)
            def do_DELETE(self): hub._answer(self)
            def log_message(self, *args): pass

        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.server.daemon_threads = True
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.address = 'http://127.0.0.1:%d/api/v3' % self.server.server_address[1]
        self.arguments = ['-KaernGitHubAPI', self.address]
        self.signins = signins.SignIns(self)

    # --- answering

    @contextlib.contextmanager
    def delay_reply(self, name):
        """Hold the next answer to `name` on the wire. The event says the server has already done its part."""
        ready, release = threading.Event(), threading.Event()
        self.delayed[name] = ready, release
        try:
            yield ready
        finally:
            self.delayed.pop(name, None)
            release.set()

    def _answer(self, request):
        if self.signins.answers(request): return
        length = int(request.headers.get('Content-Length') or 0)
        body = json.loads(request.rfile.read(length) or b'{}')
        self.now.query = query = body.get('query', '')
        named = re.match(r'\s*(query|mutation) (\w+)', query)
        name = named.group(2) if named else 'compare' if '/compare/' in request.path else request.path.rsplit('/', 1)[-1].split('?')[0]
        self.asked.append((name, body.get('variables') or body))
        self.hold.wait(60)
        isMore = (body.get('variables') or {}).get('after') or name == 'PullRequestComments'
        if isMore: self.more.wait(60)
        if name == 'PullRequests': self.first.wait(60)
        trouble = self.trouble or self.troubles.get(name)
        if callable(trouble): trouble = trouble()
        if trouble == 'lost': self._write(request, named, name, body)
        if trouble in ('silence', 'lost'):
            request.close_connection = True
            request.connection.close()
            return
        isWrite = named.group(1) == 'mutation' if named else request.command != 'GET' and request.path.startswith('/api/v3/repos/')
        status, headers, answer = trouble or (self._write(request, named, name, body) if isWrite else self._reply(request, name, body.get('variables') or {}))
        data = answer.encode() if isinstance(answer, str) else json.dumps(answer).encode()
        delayed = self.delayed.pop(name, None)
        if delayed:
            ready, release = delayed
            ready.set()
            release.wait(60)
        try:
            request.send_response(status)
            for key, value in headers.items(): request.send_header(key, value)
            request.send_header('Content-Type', 'application/json')
            request.send_header('Content-Length', str(len(data)))
            request.end_headers()
            request.wfile.write(data)
        except OSError:
            pass  # the app stopped waiting

    def _knows(self, request): return (request.headers.get('Authorization') or '').removeprefix('Bearer ') in self.tokens

    def _write(self, request, named, name, body):
        if not self._knows(request): return 401, {}, {'message': 'Bad credentials', 'status': '401'}
        if not named:
            status, answer = self.writer.rest(request.command, request.path.removeprefix('/api/v3/'), body)
            return status, {}, answer
        given = body['variables']
        try:
            if name in ('MarkFilesAsViewed', 'UnmarkFilesAsViewed'): return 200, {}, {'data': self.writer.viewed(name, given)}
            return 200, {}, {'data': {'done': self.writer.mutation(name, given['input'])}}
        except pullwrites.Refused as refused: return pullwrites.error(name, refused)

    def _reply(self, request, name, variables):
        if not self._knows(request): return 401, {}, {'message': 'Bad credentials', 'status': '401'}
        if name == 'user': return 200, {}, {'login': self.viewer, 'name': NAMES.get(self.viewer), 'id': 1, 'email': None}
        if name == 'compare':
            base, head = request.path.split('/compare/')[1].split('?')[0].split('...')
            try: return 200, {}, {'status': 'diverged', 'merge_base_commit': {'sha': self.compare(base, head)}, 'total_commits': 1, 'commits': []}
            except Exception: return 404, {}, {'message': 'No common ancestor between %s and %s.' % (base, head), 'status': '404'}
        if name == 'pulls':
            # The ones from a branch, by its owner and name.
            given = urllib.parse.parse_qs(request.path.split('?')[1])
            owner, _, branch = given['head'][0].partition(':')
            some = [self._row(p) for p in sorted(self.pulls, key=lambda p: p['opened'], reverse=True) if p['head'] == branch]
            some = [r for r in some if r['headRepositoryOwner']['login'] == owner]
            at, size = int(given['page'][0]), int(given['per_page'][0])
            return 200, {}, [{'number': r['number'], 'state': 'open' if r['state'] == 'OPEN' else 'closed', 'merged_at': r['mergedAt'],
                              'head': {'ref': branch, 'sha': r['headRefOid'], 'repo': {'full_name': r['headRepository']['nameWithOwner']}}} for r in some[(at - 1) * size:at * size]]
        viewer = {'login': self.viewer, 'name': NAMES.get(self.viewer)}
        if name == 'YourPullRequests':
            opened = [p for p in self.pulls if p['state'] == 'OPEN']
            waiting = [p for p in opened if self.viewer in p['asked'] or p['number'] in self.team]
            def found(some):
                some = sorted(some, key=lambda p: p['updated'], reverse=True)
                return {'issueCount': len(some), 'nodes': [self._row(p) for p in some[:variables['count']]]}
            return 200, {}, {'data': {'viewer': viewer, 'yours': found([p for p in opened if p['author'] == self.viewer]), 'waiting': found(waiting)}}
        if name == 'VerifyPendingReview':
            for number, page in self.pages.items():
                review = page.get('pending')
                if not review or variables['review'] != review['id']: continue
                pull = next(p for p in self.pulls if p['number'] == number)
                pending = [dict(id=c['id'], body=c['body']) for t in page['threads'] for c in t['comments'] if c['state'] == 'PENDING']
                start = int(variables.get('after') or 0)
                end = start + 100
                comments = {'totalCount': len(pending), 'nodes': pending[start:end],
                            'pageInfo': {'hasNextPage': end < len(pending), 'endCursor': str(end)}}
                node = dict(review, comments=comments, state='PENDING', pullRequest={'id': 'PR_%d' % number, 'headRefOid': self._row(pull)['headRefOid']})
                return 200, {}, {'data': {'node': node}}
            return 200, {}, {'data': {'node': None}}
        if name == 'PullRequestComments':
            threads = {t['id']: t for page in self.pages.values() for t in page['threads']}
            answer = {}
            for key, id in variables.items():
                if key[0] != 't': continue
                start, some = int(variables['a' + key[1:]]), self._comments(threads[id])
                answer[key] = {'comments': {'pageInfo': {'hasNextPage': start + 100 < len(some), 'endCursor': str(start + 100)}, 'nodes': some[start:start + 100]}}
            return 200, {}, {'data': answer}
        asked = variables['owner'] + '/' + variables['name']
        if name == 'ReviewersToAsk':
            words = (variables.get('text') or '').lower()
            some = [self._person(login) for login in self.people if words in login or words in (NAMES.get(login) or '').lower()]
            return 200, {}, {'data': {'repository': {'assignableUsers': {'nodes': some}}}}
        pulls = self.pulls if asked.lower() == self.repository.lower() else self.others.get(asked)
        if pulls is None:
            return 200, {}, {'data': {'viewer': viewer, 'repository': None}, 'errors': [
                {'type': 'NOT_FOUND', 'path': ['repository'], 'message': "Could not resolve to a Repository with the name '%s'." % asked}]}
        if name == 'BranchPullRequests':
            answer = {}
            for key, value in variables.items():
                if re.fullmatch(r'b\d+', key):
                    some = sorted((p for p in pulls if p['head'] == value and p['state'] in ('OPEN', 'MERGED')), key=lambda p: p['updated'], reverse=True)
                    answer[key] = {'nodes': [self._row(p) for p in some[:2]], 'pageInfo': {'hasNextPage': len(some) > 2}}
                elif re.fullmatch(r'n\d+', key):
                    answer[key] = next((self._row(p) for p in pulls if p['number'] == value), None)
            return 200, {}, {'data': {'viewer': viewer, 'repository': answer}}
        if 'number' in variables: return self._page_reply(name, variables, viewer, asked, pulls)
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

    # --- a pull request's page

    def page(self, number):
        """What is on a pull request's page (a plain one, until a check says more)."""
        return self.pages.setdefault(number, page())

    def _page_reply(self, name, variables, viewer, asked, pulls):
        p = next((p for p in pulls if p['number'] == variables['number']), None)
        if p is None:
            return 200, {}, {'data': {'viewer': viewer, 'repository': {'nameWithOwner': asked, 'viewerPermission': 'WRITE', 'pullRequest': None}}, 'errors': [
                {'type': 'NOT_FOUND', 'path': ['repository', 'pullRequest'], 'message': 'Could not resolve to a PullRequest with the number of %d.' % variables['number']}]}
        page, after = self.page(p['number']), int(variables.get('after') or 0)
        if name == 'PullRequestCommits':
            return 200, {}, {'data': {'repository': {'pullRequest': {'baseRefOid': page['base'] or '%040x' % 1, 'headRefOid': self._row(p)['headRefOid']}}}}
        def part(items, size, make):
            return {'totalCount': len(items), 'pageInfo': {'hasNextPage': after + size < len(items), 'endCursor': str(after + size)},
                    'nodes': [make(i) for i in items[after:after + size]]}
        def checks():
            # Without checks of its own, a page has the ones the row counts.
            some = page['checks'] if page['checks'] is not None else [
                check('job %s %d' % (state.lower(), i), **({'status': 'IN_PROGRESS'} if state == 'IN_PROGRESS' else {'conclusion': state}))
                for state, count in (p['checks'] or {}).items() for i in range(count)]
            return {'contexts': part(some, 100, self._check)} if some else None
        def files(): return part(page['files'], 100, self._file)
        # Its checks can fail to come while all the rest does.
        failed = {}
        denied = page.get('checks_fail') == 'forbidden'
        if denied:
            failed = {'errors': [{'type': 'FORBIDDEN', 'path': ['repository', 'pullRequest', field], 'message': 'Checks are not accessible by this token.'}
                                 for field in ('statusCheckRollup', 'checks')]}
        elif page.get('checks_fail'):
            failed = {'errors': [{'type': 'RESOURCE_LIMITS_EXCEEDED', 'path': ['repository', 'pullRequest', 'checks'], 'message': 'Resource limits for this query exceeded.'}]}
        if name == 'PullRequestTimeline': answer = {'timelineItems': part(page['timeline'], 100, self._event)}
        elif name == 'PullRequestThreads': answer = {'reviewThreads': part(page['threads'], 40, self._thread)}
        elif name == 'PullRequestFiles': answer = {'files': files()}
        elif name == 'PullRequestChecks': return 200, {}, {'data': {'repository': {'pullRequest': {'checks': None if failed else checks()}}}, **failed}
        else:
            row = self._row(p)
            if denied: row['statusCheckRollup'] = None
            ended = p['state'] != 'OPEN'
            words = self._text(dict(page['text'], author=p['author'], id='PR_%d' % p['number']))
            words.update(url=row['url'], createdAt=p['opened'], viewerCanUpdate=self._writes(page) or p['author'] == self.viewer)
            return 200, {}, {**failed, 'data': {'viewer': viewer, 'repository': {'nameWithOwner': asked, 'viewerPermission': page['permission'], 'pullRequest': {
                **row, **words, 'viewerCanReact': not page['locked'], 'locked': page['locked'], 'baseRefOid': page['base'] or '%040x' % 1,
                'mergeable': 'UNKNOWN' if ended else page['mergeable'], 'mergeStateStatus': 'UNKNOWN' if ended else page['status'], 'isInMergeQueue': False,
                'additions': sum(f['additions'] for f in page['files']), 'deletions': sum(f['deletions'] for f in page['files']), 'changedFiles': len(page['files']),
                'autoMergeRequest': None, 'headRef': {'name': p['head']} if page['has_branch'] else None,
                'mergeCommit': page['merged_as'] and {'oid': page['merged_as']}, 'mergedBy': page['merged_by'] and self._person(page['merged_by']),
                'labels': {'nodes': [dict(zip(('name', 'color', 'description'), label)) for label in page['labels']]},
                'suggestedReviewers': [{'isAuthor': a, 'isCommenter': c, 'reviewer': self._person(login)} for login, a, c in page['suggested']],
                'pending': {'nodes': [{'id': page['pending']['id'], 'body': page['pending']['body']}] if page['pending'] else []},
                'checks': None if failed else checks(), 'files': files()}}}}
        return 200, {}, {'data': {'repository': {'pullRequest': answer}}}

    def _writes(self, page): return page['permission'] in ('WRITE', 'MAINTAIN', 'ADMIN')

    def _person(self, login): return login and {'__typename': 'Bot' if login in BOTS else 'User', 'login': login, 'name': NAMES.get(login)}

    def _text(self, t):
        mine = t['author'] == self.viewer
        return {'id': t['id'], 'url': 'https://github.com/%s/pull/1#%s' % (self.repository, t['id']), 'createdAt': ago(t['at']),
                'lastEditedAt': ago(t['edited']) if t['edited'] is not None else None, 'body': t['body'], 'bodyHTML': html(t['body']) if t['body'] else '',
                'viewerDidAuthor': mine, 'viewerCanUpdate': mine, 'viewerCanDelete': mine, 'isMinimized': t['hidden'] is not None,
                'minimizedReason': t['hidden'], 'author': self._person(t['author']), 'reactionGroups': [
                    {'content': kind, 'viewerHasReacted': self.viewer in who, 'reactors': {'totalCount': len(who), 'nodes': [self._person(w) for w in who[:10]]}}
                    for kind, who in t['reactions'].items()]}

    def _comments(self, t): return [dict(self._text(c), state=c['state']) for c in t['comments']]

    def _thread(self, t):
        done = t['resolved'] is not None
        comments = self._comments(t)
        return {'id': t['id'], 'isResolved': done, 'isOutdated': t['outdated'], 'path': t['path'], 'line': None if t['outdated'] or t['on_file'] else t['line'],
                'startLine': None if t['outdated'] else t['first'], 'originalLine': None if t['on_file'] else t['original'], 'originalStartLine': t['first'],
                'diffSide': t['side'], 'startDiffSide': t['first'] and t['side'], 'subjectType': 'FILE' if t['on_file'] else 'LINE', 'viewerCanReply': True,
                'viewerCanResolve': not done, 'viewerCanUnresolve': done, 'resolvedBy': self._person(t['resolved']),
                'start': {'nodes': [{'diffHunk': t['hunk'], 'pullRequestReview': t['review'] and {'id': t['review']}, 'originalCommit': {'oid': 'c' * 40}}]},
                'comments': {'totalCount': len(comments), 'pageInfo': {'hasNextPage': len(comments) > 50, 'endCursor': '50'}, 'nodes': comments[:50]}}

    def _file(self, f):
        return {'path': f['path'], 'additions': f['additions'], 'deletions': f['deletions'], 'changeType': f['kind'], 'viewerViewedState': f['viewed']}

    def _check(self, c):
        done = c['status'] == 'COMPLETED'
        return {'__typename': 'CheckRun', 'name': c['name'], 'status': c['status'], 'conclusion': c['conclusion'], 'startedAt': ago(c['started']) if c['status'] != 'QUEUED' else None,
                'completedAt': ago(c['started'] - c['took'] / 60) if done else None, 'permalink': 'https://github.com/%s/actions/runs/%d/job/1' % (self.repository, c['run']),
                'checkSuite': {'app': {'databaseId': 15368}, 'workflowRun': {'databaseId': c['run'], 'event': 'pull_request', 'workflow': {'databaseId': 9, 'name': c['workflow']}}}}

    def _event(self, item):
        kind, e = item
        if kind in ('IssueComment', 'PullRequestReview'):
            answer = dict(self._text(e), __typename=kind)
            if kind == 'PullRequestReview': answer.update(state=e['state'], submittedAt=ago(e['at']))
            return answer
        if kind == 'PullRequestCommit':
            return {'__typename': kind, 'id': e['id'], 'commit': {'oid': e['oid'], 'messageHeadline': e['summary'], 'committedDate': ago(e['at']),
                                                                  'author': {'name': NAMES.get(e['author'], e['author']), 'user': self._person(e['author'])}}}
        answer = {'__typename': kind, 'id': e['id'], 'createdAt': ago(e['at']), 'actor': self._person(e['actor'])}
        for key, value in e.items():
            if key in ('id', 'at', 'actor'): continue
            if key in ('beforeCommit', 'afterCommit', 'commit'): value = {'oid': value}
            elif key == 'requestedReviewer': value = self._person(value)
            elif key == 'review': value = {'author': self._person(value)}
            answer[key] = value
        return answer

    def _row(self, p):
        person = self._person
        def first(name, items):
            """No more of them than were asked for."""
            most = re.search(name + r'\(first: (\d+)\)', getattr(self.now, 'query', ''))
            return items[:int(most.group(1))] if most else items
        reviews = [dict(state=state, author=person(login)) for login, state in (r.split() for r in p['reviews'])]
        ended = None if p['state'] == 'OPEN' else p['updated']
        return {
            'number': p['number'], 'title': p['title'], 'url': 'https://github.com/%s/pull/%d' % (self.repository, p['number']),
            'state': p['state'], 'isDraft': p['draft'], 'createdAt': p['opened'], 'updatedAt': p['updated'], 'closedAt': ended,
            'mergedAt': ended if p['state'] == 'MERGED' else None, 'author': person(p['author']), 'viewerDidAuthor': p['author'] == self.viewer,
            'isCrossRepository': p['fork'], 'headRefName': p['head'], 'baseRefName': p['base'],
            'headRefOid': self.pages.get(p['number'], {}).get('head') or '%040x' % p['number'],
            'headRepositoryOwner': {'login': p['author'] if p['fork'] else self.repository.split('/')[0]},
            'headRepository': {'nameWithOwner': '%s/%s' % ((p['author'] if p['fork'] else self.repository.split('/')[0]), self.repository.split('/')[1])}, 'reviewDecision': p['decision'],
            'reviewRequests': {'nodes': [{'requestedReviewer': None if a == '?' else person(a)} for a in first('reviewRequests', p['asked'])]},
            'latestReviews': {'nodes': first('latestReviews', reviews)},
            'latestOpinionatedReviews': {'nodes': first('latestOpinionatedReviews', [r for r in reviews if r['state'] != 'COMMENTED'])},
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
