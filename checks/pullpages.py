"""What the stand-in GitHub (github.py) has on a pull request's page: its description, the timeline, the conversations on
lines, its files and checks. A check makes one with `page(…)`, puts it in `hub.pages[number]`, and reads it back after the app
changed something.

Texts are written in the little of Markdown the checks need, and handed out as the HTML GitHub makes of it (`html`)."""
import html as entities, itertools, re

SERIAL = itertools.count(1)


def html(text):
    """GitHub's HTML for a text: headings, paragraphs, lists and tasks, quotes, code, `code`, **bold**, links, @people and #12.
    A text that starts with "<" is HTML already."""
    if text.startswith('<'): return text
    def inline(s):
        s = entities.escape(s, quote=False)
        s = re.sub(r'`([^`]+)`', r'<code class="notranslate">\1</code>', s)
        s = re.sub(r'\*\*([^*]+)\*\*', r'<strong>\1</strong>', s)
        s = re.sub(r'\[([^\]]+)\]\(([^)]+)\)', r'<a href="\2" rel="nofollow">\1</a>', s)
        s = re.sub(r'(?<![\w/])@([\w-]+)', r'<a class="user-mention notranslate" data-hovercard-type="user" href="https://github.com/\1">@\1</a>', s)
        return re.sub(r'(?<![\w&/])#(\d+)', r'<a class="issue-link js-issue-link" href="https://github.com/progresshans/powerlens/pull/\1">#\1</a>', s)
    out, lines = [], text.split('\n')
    while lines:
        line = lines.pop(0)
        if not line.strip(): continue
        if line.startswith('```'):
            code = []
            while lines and not lines[0].startswith('```'): code.append(lines.pop(0))
            if lines: lines.pop(0)
            name = line[3:].strip()
            out.append('<div class="highlight%s"><pre class="notranslate">%s</pre></div>' % (' highlight-source-' + name if name else '', entities.escape('\n'.join(code))))
        elif re.match(r'#{1,6} ', line):
            level = len(line) - len(line.lstrip('#'))
            out.append('<h%d dir="auto">%s</h%d>' % (level, inline(line[level:].strip()), level))
        elif line.startswith('>'):
            quoted = [line[1:].strip()]
            while lines and lines[0].startswith('>'): quoted.append(lines.pop(0)[1:].strip())
            out.append('<blockquote>\n%s\n</blockquote>' % html('\n'.join(quoted)))
        elif re.match(r'[-*] ', line):
            items = [line[2:]]
            while lines and re.match(r'[-*] ', lines[0]): items.append(lines.pop(0)[2:])
            tasks = [re.match(r'\[([ xX])\] (.*)', i) for i in items]
            if all(tasks):
                out.append('<ul class="contains-task-list">\n%s\n</ul>' % '\n'.join(
                    '<li class="task-list-item"><input type="checkbox" id="" disabled="" class="task-list-item-checkbox"%s> %s</li>'
                    % (' checked=""' if t.group(1) != ' ' else '', inline(t.group(2))) for t in tasks))
            else:
                out.append('<ul dir="auto">\n%s\n</ul>' % '\n'.join('<li>%s</li>' % inline(i) for i in items))
        else:
            words = [line]
            while lines and lines[0].strip() and not re.match(r'([-*>] ?|#{1,6} |```)', lines[0]): words.append(lines.pop(0))
            out.append('<p dir="auto">%s</p>' % '<br>\n'.join(inline(w) for w in words))
    return '\n'.join(out)


def text(author, body, at, kind='IC', edited=None, reactions=None, hidden=None, state=None):
    """Something written by `author`, `at` minutes ago. `reactions`: {'THUMBS_UP': ['minji-park']}."""
    return dict(id='%s_%d' % (kind, next(SERIAL)), author=author, body=body, at=at, edited=edited, reactions=dict(reactions or {}), hidden=hidden, state=state)


def comment(author, body, at, **more): return ('IssueComment', text(author, body, at, 'IC', **more))
def review(author, state, body, at, **more): return ('PullRequestReview', text(author, body, at, 'PRR', state=state, **more))
def commit(oid, summary, author, at): return ('PullRequestCommit', dict(id='PRC_' + oid, oid=oid, summary=summary, author=author, at=at))
def event(kind, actor, at, **more): return (kind, dict(id='EV_%d' % next(SERIAL), actor=actor, at=at, **more))


def thread(path, line, comments, review=None, first=None, side='RIGHT', hunk='', outdated=False, resolved=None, on_file=False, original=None):
    """A conversation: `comments` are texts (`text(…, kind='PRRC')`), `review` the id of the review it was begun in, `resolved` who
    resolved it."""
    for c in comments: c['state'] = c['state'] or 'SUBMITTED'
    return dict(id='PRRT_%d' % next(SERIAL), path=path, line=line, first=first, comments=comments, review=review, side=side, hunk=hunk,
                outdated=outdated, resolved=resolved, on_file=on_file, original=original or line)


def check(name, status='COMPLETED', conclusion='SUCCESS', workflow='CI', started=60, took=72, run=501):
    """A check that began `started` minutes ago and took `took` seconds."""
    return dict(name=name, status=status, conclusion=conclusion if status == 'COMPLETED' else None, workflow=workflow, started=started, took=took, run=run)


def file(path, additions, deletions, kind='MODIFIED', viewed='UNVIEWED'):
    return dict(path=path, additions=additions, deletions=deletions, kind=kind, viewed=viewed)


def page(body='', timeline=(), threads=(), files=(), checks=None, labels=(), suggested=(), head=None, base=None, permission='WRITE',
         mergeable='MERGEABLE', status='CLEAN', reactions=None, edited=None, has_branch=True, merged_as=None, merged_by=None, locked=False):
    """A pull request's page. `head` and `base`: the commits (ids) GitHub names. `suggested`: (login, isAuthor, isCommenter)."""
    return dict(text=text(None, body, 0, 'PR', reactions=reactions, edited=edited), timeline=list(timeline), threads=list(threads), files=list(files),
                checks=checks, labels=list(labels), suggested=list(suggested), head=head, base=base, permission=permission, mergeable=mergeable,
                status=status, has_branch=has_branch, merged_as=merged_as, merged_by=merged_by, locked=locked, pending=None)
