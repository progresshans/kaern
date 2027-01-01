"""A PR checkout with a stash. Undo must refuse before changing HEAD, the files or the index.

Only the stash's index has a change to the first file. A partial restore would put the second
one back anyway. A missing stash must also be caught before a checkout or a hook runs.
"""
import os, subprocess, sys
from pathlib import Path
sys.path.insert(0, os.path.dirname(__file__))
from pullsample import *

mode = sys.argv[1] if len(sys.argv) > 1 else 'light'
hub = GitHub(REPOSITORY)
hub.pulls = board()
root = Path(PL).resolve()
assert root.is_relative_to(Path(RUN_DIR).resolve())
branch = 'pr/15-shortfall-markers'
made = {}


def run(*args, folder=root):
    return subprocess.run([GIT, *args], cwd=folder, env=ENV, check=True, capture_output=True, text=True).stdout.rstrip('\n')


def prepare():
    run('stash', 'push', '-q', '-u', '-m', 'original sample')
    pr = board_page(hub)
    def files(folder, ref):
        return {line for line in run('ls-tree', '-r', ref, folder=folder).splitlines() if line.startswith('100644 ') and line.endswith('.swift')}
    same = sorted(files(root, 'HEAD') & files(bare(), pr['head']))
    a, b = (line.split('\t', 1)[1] for line in same[:2])
    for name in (a, b):
        with (root / name).open('a') as f: f.write('\n// staged before checkout\n')
    run('add', '--', a, b)
    run('restore', '--source=HEAD', '--worktree', '--', a)
    made.update(a=a, b=b, index=run('write-tree'), before=run('branch', '--show-current'))


def state():
    return (run('branch', '--show-current'), run('rev-parse', 'HEAD'), run('write-tree'), run('status', '--porcelain'),
            run('stash', 'list', '--format=%H'), (root / a).read_bytes(), (root / b).read_bytes())


def checkout():
    k('pulls', 'checkOut', branch, 'stash')
    settle(lambda d: shown(d)['isCheckedOut'] and not d['active']['activity'], label='checkout with stash')
    marker.unlink(missing_ok=True)
    assert run('stash', 'show', '--name-only') == b
    assert set(run('diff', '--name-only', 'refs/stash^1', 'refs/stash^2').splitlines()) == {a, b}
    return run('rev-parse', 'refs/stash')


def reset_sample():
    run('switch', '-q', made['before'])
    run('stash', 'pop', '--index', '-q')
    settle(lambda d: not shown(d)['isCheckedOut'] and d['active']['branch'] == made['before'], label='back before checkout')
    assert run('write-tree') == made['index']


launch_prepared(mode, prepare=on_ssh(then=prepare), extra=hub.arguments)
try:
    a, b = made['a'], made['b']
    k('fakeAccount', 'progresshans', 'github.com', 'Han', 'Hyeonjin')
    show_tab('powerlens')
    settle(lambda d: pulls(d)['stage'] == 'ready', label='PR list')
    open_page(15)
    hook = root / '.git/hooks/post-checkout'
    marker = Path(RUN_DIR) / 'changed-branch'
    hook.parent.mkdir(exist_ok=True)
    hook.write_text('#!/bin/sh\ntouch "%s"\n' % marker)
    hook.chmod(0o755)
    checkout()
    original = (root / a).read_bytes()
    (root / a).write_bytes(original + b'\n// edited after checkout\n')
    settle(lambda d: d['phase6']['changeCount'] == 1, label='new changes')
    def refuse(label):
        before = state()
        k('undo')
        d = settle(lambda d: not d['active']['activity'] and d['active']['alert'], label=label)
        assert before == state() and not marker.exists(), (label, d['active']['alert'])
        k('dismiss')
    refuse('only the index in the stash has a change to this file')
    (root / a).write_bytes(original)
    settle(lambda d: d['phase6']['changeCount'] == 0, label='clean')
    # The dropped object is still readable. That alone doesn't make it a stash we can pop.
    reset_sample()
    stash = checkout()
    run('stash', 'drop', '-q')
    settle(label='entry removed elsewhere')
    refuse('stash removed')
    run('stash', 'store', '-m', 'restored entry', stash)
    reset_sample()
    stash = checkout()
    k('undo')
    settle(lambda d: d['active']['branch'] == made['before'] and not d['active']['activity'], label='undo after fixing both problems')
    assert marker.exists() and run('write-tree') == made['index']
    assert run('diff', '--name-only') == a and run('diff', '--cached', '--name-only').splitlines() == [a, b]
    assert stash not in run('stash', 'list', '--format=%H') and (root / a).read_bytes() == original
    print('OK t_pullstash', mode)
finally:
    quit_app()
