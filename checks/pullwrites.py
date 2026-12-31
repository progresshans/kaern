"""What the stand-in GitHub (github.py) does when the app changes something on a pull request's page: comments, answers, reviews,
viewed files, requests for reviews, checks that run again. It changes `hub.pages` and `hub.pulls` as GitHub would, and answers with
what the app asked to get back."""
import time
from pullpages import event, review, text


def now(): return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())


class Refused(Exception):
    """GitHub turns the change down: the kind of error, and its words."""


def error(name, refused):
    kind, message = refused.args
    return 200, {}, {'data': {'done': None}, 'errors': [{'type': kind, 'path': ['done'], 'message': message}]}


class Writer:
    def __init__(self, hub): self.hub = hub

    # --- finding things

    def _pull(self, id):
        number = int(id.split('_')[1])
        return next(p for p in self.hub.pulls if p['number'] == number), self.hub.page(number)

    def _pages(self): return ((next(p for p in self.hub.pulls if p['number'] == n), page) for n, page in self.hub.pages.items() if any(p['number'] == n for p in self.hub.pulls))

    def _thread(self, id):
        for pull, page in self._pages():
            for t in page['threads']:
                if t['id'] == id: return pull, page, t
        raise Refused('NOT_FOUND', "Could not resolve to a node with the global id of '%s'" % id)

    def _review(self, id):
        for pull, page in self._pages():
            if page['pending'] and page['pending']['id'] == id: return pull, page
        raise Refused('NOT_FOUND', "Could not resolve to a node with the global id of '%s'" % id)

    def _text(self, id):
        """A comment, a review or a description, with where it is."""
        for pull, page in self._pages():
            if id == 'PR_%d' % pull['number']: return page['text'], None
            for kind, item in page['timeline']:
                if kind in ('IssueComment', 'PullRequestReview') and item['id'] == id: return item, page['timeline']
            for t in page['threads']:
                for c in t['comments']:
                    if c['id'] == id: return c, t['comments']
        raise Refused('NOT_FOUND', "Could not resolve to a node with the global id of '%s'" % id)

    # --- changing them

    def _begin(self, page, body=''):
        if page['pending']: raise Refused('UNPROCESSABLE', 'User can only have one pending review per pull request')
        page['pending'] = {'id': 'PRR_mine%d' % len(self.hub.asked), 'body': body}
        return page['pending']['id']

    def _add_thread(self, page, given, review):
        path, line = given['path'], given.get('line')
        if not any(f['path'] == path for f in page['files']): raise Refused('UNPROCESSABLE', 'Path is not part of the pull request')
        said = text(self.hub.viewer, given['body'], now(), 'PRRC', state='PENDING')
        t = dict(id='PRRT_new%d' % len(self.hub.asked), path=path, line=line, first=given.get('startLine'), comments=[said], review=review, side=given.get('side', 'RIGHT'),
                 hunk='', outdated=False, resolved=None, on_file=line is None, original=line)
        page['threads'].append(t)
        return t

    def _submit(self, pull, page, decision, body):
        state = {'APPROVE': 'APPROVED', 'REQUEST_CHANGES': 'CHANGES_REQUESTED', 'COMMENT': 'COMMENTED'}[decision]
        mine, you = page['pending'], self.hub.viewer
        some = [c for t in page['threads'] for c in t['comments'] if c['state'] == 'PENDING']
        if state != 'COMMENTED' and pull['author'] == you: raise Refused('UNPROCESSABLE', 'Can not %s your own pull request' % decision.lower().replace('_', ' '))
        if state != 'APPROVED' and not body and not some: raise Refused('UNPROCESSABLE', 'Review body can not be blank')
        for c in some: c['state'] = 'SUBMITTED'
        page['pending'] = None
        # (A review that was begun keeps its words when it gets none, and has none when it gets an empty text.)
        item = review(you, state, mine['body'] if body is None else body, now())
        item[1]['id'] = mine['id']
        page['timeline'].append(item)
        if pull['author'] != you:
            pull['reviews'] = [r for r in pull['reviews'] if not (r.startswith(you + ' ') and state != 'COMMENTED')] + ['%s %s' % (you, state)]
            # (One of a team that was asked is enough.)
            pull['asked'] = [a for a in pull['asked'] if a != you and not (a == '?' and pull['number'] in self.hub.team)]
        return item[1]

    def _review_answer(self, item): return {'pullRequestReview': dict(self.hub._text(item), state=item['state'], submittedAt=item['at'])}

    def mutation(self, name, given):
        hub = self.hub
        if name == 'AddComment':
            pull, page = self._pull(given['subjectId'])
            if page['locked'] and not hub._writes(page): raise Refused('FORBIDDEN', 'This conversation is locked')
            said = text(hub.viewer, given['body'], now())
            page['timeline'].append(('IssueComment', said))
            return {'commentEdge': {'node': hub._text(said)}}
        if name == 'AddPullRequestReviewThreadReply':
            pull, page, t = self._thread(given['pullRequestReviewThreadId'])
            if page['pending'] and not given.get('pullRequestReviewId'): raise Refused('UNPROCESSABLE', 'User can only have one pending review per pull request')
            said = text(hub.viewer, given['body'], now(), 'PRRC', state='PENDING' if given.get('pullRequestReviewId') else 'SUBMITTED')
            t['comments'].append(said)
            # GitHub makes a review of its own of an answer.
            if said['state'] == 'SUBMITTED': page['timeline'].append(review(hub.viewer, 'COMMENTED', '', now()))
            return {'comment': dict(hub._text(said), state=said['state'])}
        if name in ('ResolveReviewThread', 'UnresolveReviewThread'):
            t = self._thread(given['threadId'])[2]
            t['resolved'] = hub.viewer if name == 'ResolveReviewThread' else None
            return {'thread': hub._thread(t)}
        if name in ('UpdatePullRequest', 'UpdateIssueComment', 'UpdatePullRequestReview', 'UpdatePullRequestReviewComment'):
            id = next(value for key, value in given.items() if key != 'body')
            there, _ = self._text(id)
            there.update(body=given['body'], edited=now())
            return {'text': dict(hub._text(dict(there, id=id, author=there['author'] or hub.viewer)), state=there.get('state') or 'SUBMITTED')}
        if name in ('DeleteIssueComment', 'DeletePullRequestReviewComment'):
            there, among = self._text(given['id'])
            among[:] = [i for i in among if (i[1] if isinstance(i, tuple) else i) is not there]
            for _, page in self._pages():
                page['threads'] = [t for t in page['threads'] if t['comments']]
                if there['state'] == 'PENDING' and not any(c['state'] == 'PENDING' for t in page['threads'] for c in t['comments']): page['pending'] = None
            return {'clientMutationId': None}
        if name in ('AddReaction', 'RemoveReaction'):
            there, _ = self._text(given['subjectId'])
            who = there['reactions'].setdefault(given['content'], [])
            if name == 'AddReaction' and hub.viewer not in who: who.append(hub.viewer)
            if name == 'RemoveReaction' and hub.viewer in who: who.remove(hub.viewer)
            there['reactions'] = {kind: some for kind, some in there['reactions'].items() if some}
            return {'subject': {'reactionGroups': hub._text(dict(there, author=there['author'] or hub.viewer))['reactionGroups']}}
        if name == 'AddPullRequestReview':
            pull, page = self._pull(given['pullRequestId'])
            id = self._begin(page, given.get('body') or '')
            for t in given.get('threads') or []: self._add_thread(page, t, id)
            if not given.get('event'): return {'pullRequestReview': {'id': id}}
            try: return self._review_answer(self._submit(pull, page, given['event'], given.get('body') or ''))
            except Refused:
                self.mutation('DeletePullRequestReview', {'pullRequestReviewId': id})
                raise
        if name == 'AddPullRequestReviewThread':
            pull, page = self._review(given['pullRequestReviewId'])
            return {'thread': hub._thread(self._add_thread(page, given, given['pullRequestReviewId']))}
        if name == 'SubmitPullRequestReview':
            pull, page = self._review(given['pullRequestReviewId'])
            return self._review_answer(self._submit(pull, page, given['event'], given.get('body')))
        if name == 'DeletePullRequestReview':
            pull, page = self._review(given['pullRequestReviewId'])
            page['pending'] = None
            for t in page['threads']: t['comments'] = [c for c in t['comments'] if c['state'] != 'PENDING']
            page['threads'] = [t for t in page['threads'] if t['comments']]
            return {'clientMutationId': None}
        if name == 'MarkPullRequestReadyForReview':
            pull, page = self._pull(given['pullRequestId'])
            pull['draft'] = False
            page['timeline'].append(event('ReadyForReviewEvent', hub.viewer, now()))
            return {'clientMutationId': None}
        raise Refused('UNKNOWN', 'The stand-in knows no ' + name)

    def viewed(self, name, inputs):
        for given in inputs.values():
            _, page = self._pull(given['pullRequestId'])
            f = next((f for f in page['files'] if f['path'] == given['path']), None)
            if f is None: raise Refused('NOT_FOUND', 'Could not resolve to a file')
            f['viewed'] = 'VIEWED' if name == 'MarkFilesAsViewed' else 'UNVIEWED'
        return {key.replace('i', 'f'): {'clientMutationId': None} for key in inputs}

    def rest(self, method, path, body):
        """repos/<owner>/<name>/…"""
        parts = path.split('/')
        if parts[-1] == 'requested_reviewers':
            pull, page = self._pull('PR_' + parts[-2])
            for login in body['reviewers']:
                if login == pull['author']: return 422, {'message': 'Review cannot be requested from pull request author.'}
                pull['asked'] = [a for a in pull['asked'] if a != login] + ([login] if method == 'POST' else [])
                page['timeline'].append(event('ReviewRequestedEvent' if method == 'POST' else 'ReviewRequestRemovedEvent', self.hub.viewer, now(), requestedReviewer=login))
            return 201, {}
        if parts[-1] == 'rerun-failed-jobs':
            for pull, page in self._pages():
                for c in page['checks'] or []:
                    if c['run'] == int(parts[-2]) and c['conclusion'] == 'FAILURE':
                        c.update(status='QUEUED', conclusion=None)
                        pull['checks'] = dict(pull['checks'], FAILURE=pull['checks']['FAILURE'] - 1, QUEUED=pull['checks'].get('QUEUED', 0) + 1)
            return 201, {}
        return 404, {'message': 'Not Found'}
