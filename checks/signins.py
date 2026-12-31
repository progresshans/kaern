"""The part of the stand-in GitHub (github.py) that signs people in in the browser, and its git server, which takes the same
tokens. No browser opens in a test instance: the check reads the page's address from the dump, presses Authorize on it
(`agree`), and hands the answer to the app.

    launch_prepared(…, extra=hub.arguments + hub.signins.arguments)
    k('pulls', 'browser')
    k('pulls', 'callback', hub.signins.agree(dump()['pulls']['browser']['page']))
"""
import base64, hashlib, json, os, subprocess, threading, urllib.parse

APP, SECRET = 'Ov23liCheck', 'check-secret'
CALLBACK = 'kaern://sign-in/github'
SCOPES = 'repo workflow read:user user:email'


class SignIns:
    def __init__(self, hub):
        self.hub = hub
        self.arguments = ['-KaernGitHubClientID', APP]
        self.lasts = None    # how many seconds a token lasts (None: for good, and there's no refresh token)
        self.given = []      # the tokens it gave, in order
        self.revoked = []    # the ones the app signed out of
        self.renew = threading.Event()
        self.renew.set()     # clear() makes the next token of a sign-in wait
        self.renewals = 0
        self.folders = {}    # the repositories git can reach: 'progresshans/powerlens' → a bare repository's folder
        self.gits = []       # what git asked: (what, the token it had or None, the status)
        self._codes = {}     # code → the challenge it was asked for with
        self._refresh = {}   # refresh token → the access token it's for

    # --- the browser

    def agree(self, page, change=None):
        """Authorize on GitHub's page: the address GitHub sends the browser to. `change`: fields of it to have otherwise."""
        where, _, query = page.partition('?')
        fields = dict(urllib.parse.parse_qsl(query))
        assert where == self.hub.address.removesuffix('/api/v3') + '/login/oauth/authorize', where
        assert (fields['client_id'], fields['redirect_uri'], fields['scope'], fields['code_challenge_method']) == (APP, CALLBACK, SCOPES, 'S256'), fields
        assert len(fields['state']) == 43 and len(fields['code_challenge']) == 43, fields
        code = 'code%d' % (len(self._codes) + 1)
        self._codes[code] = fields['code_challenge']
        answer = {'code': code, 'state': fields['state']}
        answer.update(change or {})
        return CALLBACK + '?' + urllib.parse.urlencode({key: value for key, value in answer.items() if value is not None})

    # --- answering

    def answers(self, request):
        """Whether the request was for this part."""
        path = request.path.partition('?')[0]
        if path == '/login/oauth/access_token': self._reply(request, *self._token(self._body(request)))
        elif path == '/api/v3/applications/%s/token' % APP: self._reply(request, *self._revoke(request, json.loads(self._body(request))))
        elif '.git/' in path: self._git(request, path)
        else: return False
        return True

    def _body(self, request):
        if request.headers.get('Transfer-Encoding') == 'chunked':
            body = b''
            while size := int(request.rfile.readline(), 16):
                body += request.rfile.read(size)
                request.rfile.readline()
            request.rfile.readline()
            return body
        return request.rfile.read(int(request.headers.get('Content-Length') or 0))

    def _reply(self, request, status, headers, data):
        try:
            request.send_response(status)
            for key, value in headers.items(): request.send_header(key, value)
            request.send_header('Content-Length', str(len(data)))
            request.end_headers()
            request.wfile.write(data)
        except OSError: pass

    def _token(self, body):
        fields = dict(urllib.parse.parse_qsl(body.decode()))
        self.hub.asked.append(('access_token', fields.get('grant_type', 'code')))
        self.hub.hold.wait(60)
        if fields.get('grant_type') == 'refresh_token': self.renew.wait(60)
        say = lambda answer: (200, {'Content-Type': 'application/json'}, json.dumps(answer).encode())
        if (fields.get('client_id'), fields.get('client_secret')) != (APP, SECRET): return say({'error': 'incorrect_client_credentials'})
        if fields.get('grant_type') == 'refresh_token':
            before = self._refresh.pop(fields.get('refresh_token'), None)
            if not before: return say({'error': 'bad_refresh_token', 'error_description': 'The refresh token passed is incorrect or expired.'})
            # The one before is over at once.
            self.hub.tokens.discard(before)
            self.renewals += 1
        else:
            challenge = self._codes.pop(fields.get('code'), None)
            verifier = base64.urlsafe_b64encode(hashlib.sha256(fields.get('code_verifier', '').encode()).digest()).decode().rstrip('=')
            if challenge != verifier or fields.get('redirect_uri') != CALLBACK:
                return say({'error': 'bad_verification_code', 'error_description': 'The code passed is incorrect or expired.'})
        token = 'gho_check%d' % (len(self.given) + 1)
        self.given.append(token)
        self.hub.tokens.add(token)
        answer = {'access_token': token, 'token_type': 'bearer', 'scope': SCOPES.replace(' ', ',')}
        if self.lasts is not None:
            refresh = 'ghr_check%d' % len(self.given)
            self._refresh[refresh] = token
            answer.update(expires_in=self.lasts, refresh_token=refresh, refresh_token_expires_in=15897600)
        return say(answer)

    def _revoke(self, request, body):
        assert request.command == 'DELETE'
        assert request.headers['Authorization'] == 'Basic ' + base64.b64encode(('%s:%s' % (APP, SECRET)).encode()).decode()
        self.revoked.append(body['access_token'])
        self.end(body['access_token'])
        return 204, {}, b''

    def end(self, token):
        """Somebody took the sign-in back: neither the token nor its refresh token is good anymore."""
        self.hub.tokens.discard(token)
        self._refresh = {refresh: access for refresh, access in self._refresh.items() if access != token}

    def _git(self, request, path):
        """git over HTTP (git's own http-backend), for whoever has a token."""
        name, _, rest = path.lstrip('/').partition('.git/')
        body = self._body(request)
        user, _, token = base64.b64decode((request.headers.get('Authorization') or '').removeprefix('Basic ')).decode().partition(':')
        what = 'push' if 'git-receive-pack' in request.path else 'fetch'
        folder = self.folders.get(name)
        status = 401 if token not in self.hub.tokens else 200 if folder else 404
        self.gits.append((what, token or None, status))
        if status != 200:
            return self._reply(request, status, {'WWW-Authenticate': 'Basic realm="GitHub"'} if status == 401 else {}, b'')
        env = {'PATH': os.environ['PATH'], 'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_HTTP_EXPORT_ALL': '1',
               'GIT_PROJECT_ROOT': folder, 'PATH_INFO': '/' + rest, 'QUERY_STRING': request.path.partition('?')[2], 'REQUEST_METHOD': request.command,
               'REMOTE_USER': user, 'REMOTE_ADDR': '127.0.0.1', 'CONTENT_TYPE': request.headers.get('Content-Type') or '', 'CONTENT_LENGTH': str(len(body)),
               'HTTP_CONTENT_ENCODING': request.headers.get('Content-Encoding') or '', 'GIT_PROTOCOL': request.headers.get('Git-Protocol') or ''}
        output = subprocess.run(['/usr/bin/git', 'http-backend'], input=body, env=env, stdout=subprocess.PIPE).stdout
        head, _, data = output.partition(b'\r\n\r\n')
        headers = dict(line.split(': ', 1) for line in head.decode().split('\r\n') if ': ' in line)
        self._reply(request, int(headers.pop('Status', '200').split(' ')[0]), headers, data)
