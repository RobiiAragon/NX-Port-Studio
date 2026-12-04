#!/usr/bin/env python3
# An unattended Nextendo online check of an installed Mac port: no player at the keyboard.
#
# Usage: python3 scripts/online_check.py <title ID> --work <folder> [--app <path>] [--secs N] [--keep-save]
#
# It starts the installed port (/Applications or ~/Applications, found by its Info.plist DMTitleID; --app names another) the way its launcher
# would, but with no settings window and a small game window that stays in front without taking the keyboard (DM_LAUNCHER=0, DM_WINDOW_TOP=1,
# DM_WINDOW_SIZE=480x270: a covered window would present nothing, and the host takes screenshots at its presents), in Nextendo mode
# (DM_NETWORK=nextendo), with the network, NEX, TLS and account traces on, from a save of its own in --work (never the player's), and plays the
# profile's online route, dm/games/<id>/online.tsv. Then it reads the log and reports whether the game reached the route's online milestones.
#
# The account: the port gets it the way it does when the player starts it. A port Studio registered with its background agent gets it from the
# agent without a dialog (Studio registers every installed port when it starts with the agent on); an unregistered port reads the Keychain and
# macOS may ask the player once, which this check cannot answer: it then fails with "no account" after the route's time.
#
# --work: a folder for this game's online runs, outside the repository and the home folder (AGENTS.md): the game's work folder, e.g.
# "<NSP folder>/<id>-work/online". Each run writes <work>/runs/<date-time>/: log.txt (a copy of ~/Library/Logs/nxnative/<id>.log, which the
# launcher writes; the player's previous log stays as <id>.prev.log until the next launch), shots/<seconds>.png, report.json and report.md.
# The report holds no account data: the traces log no token, ID or name (docs/reference/services.md).
#
# The route, key <TAB> value lines (# comments):
#   save     new (an empty save, made fresh for every run) or a folder relative to --work, copied for every run (--keep-save: used in place)
#   keys     DM_KEYS (docs/agents/05-debugging.md, Scripted input); game frames (f<n>) rather than seconds: the host can take tens of
#            seconds before the game's first frame (the first start after a rebuild), and frames count from that frame
#   secs     the run's length, in seconds from the game's first frame
#   shots    seconds from the game's first frame at which to save a screenshot (DM_CTL "shot"), comma-separated
#   expect   <label> <TAB> <regular expression>: a log line that must appear (Python re.search)
#   traffic  <label> <TAB> <peer regex> <TAB> <bytes>: TCP or UDP sockets to a peer matching the regex (as the net trace names it: provider1:443)
#            must have received at least that many bytes in all
#   reply    <label> <TAB> <peer regex>: at least one datagram received from such a peer
# Every run also fails on a crash (the host's CRASH line or a non-zero exit before the route's end), a new [RED] line about the network, the
# account or TLS (the `[RED] launcher:` note about an absent agent excepted), or an account that was never available.
#
# Exit status: 0 = every milestone reached, 1 = a milestone missed or a failure above, 2 = the check could not run.
import argparse, datetime, json, os, plistlib, re, shutil, signal, subprocess, sys, time
from typing import NoReturn
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
NET_RED = re.compile(r'\[RED\].*(net|socket|nifm|ssl|tls|account|nextendo|friends|npns|nex|npln|resolve|dns)', re.I)
FIRST_FRAME = re.compile(r'^\[dm\] \[nvn\] frame 1:', re.M)   # the host's first-frame summary; frames before it are not counted
FIRST_FRAME_WAIT = 180   # seconds the host may take to reach it
NET_LINE = re.compile(r'^net: (?:t=\d+ )?(\w+) guest_fd=(\d+) result=(-?\d+)(?: errno=-?\d+)?(?: peer=(\S+))?')


def die(msg, code=2) -> NoReturn:
    print(f'[RED] online_check: {msg}', file=sys.stderr); sys.exit(code)


def read_route(path):
    r = {'save': 'new', 'keys': '', 'secs': 90.0, 'shots': [], 'expect': [], 'traffic': [], 'reply': []}
    for n, line in enumerate(path.read_text().splitlines(), 1):
        if not line.strip() or line.startswith('#'): continue
        k, *v = line.split('\t')
        if k in ('save', 'keys') and len(v) == 1: r[k] = v[0]
        elif k == 'secs' and len(v) == 1: r[k] = float(v[0])
        elif k == 'shots' and len(v) == 1: r[k] = [float(s) for s in v[0].split(',') if s.strip()]
        elif k == 'expect' and len(v) == 2: r[k].append((v[0], re.compile(v[1])))
        elif k == 'traffic' and len(v) == 3: r[k].append((v[0], re.compile(v[1]), int(v[2])))
        elif k == 'reply' and len(v) == 2: r[k].append((v[0], re.compile(v[1])))
        else: die(f'{path.name} line {n}: not a route line ({line!r})')
    return r


def find_app(title_id, app):
    if app:
        p = Path(app)
        if not (p / 'Contents/Info.plist').is_file(): die(f'{p} is not an app')
        return p
    for folder in (Path('/Applications'), Path.home() / 'Applications'):
        for p in sorted(folder.glob('*.app')):
            try: info = plistlib.loads((p / 'Contents/Info.plist').read_bytes())
            except (OSError, ValueError): continue
            if str(info.get('DMTitleID', '')).upper() == title_id and info.get('DMPrimaryHost'): return p
    die(f'no installed Mac port of {title_id} in /Applications or ~/Applications (build it with Studio or --platform mac-app, or pass --app)')


def executable(app):
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    exe = app / 'Contents/MacOS' / info.get('CFBundleExecutable', '')
    if not exe.is_file(): die(f'{app} has no executable')
    return exe


def sockets(lines):
    """Per guest socket (a new `socket` line starts a new one): the peer it talked to and the bytes sent and received."""
    out, cur = [], {}
    for line in lines:
        m = NET_LINE.match(line)
        if not m: continue
        op, fd, result, peer = m.group(1), int(m.group(2)), int(m.group(3)), m.group(4)
        if op == 'socket':
            s = {'fd': fd, 'peers': set(), 'sent': 0, 'recv': 0, 'datagrams_in': 0}; out.append(s); cur[fd] = s; continue
        s = cur.get(fd)
        if s is None: s = cur[fd] = {'fd': fd, 'peers': set(), 'sent': 0, 'recv': 0, 'datagrams_in': 0}; out.append(s)
        if peer: s['peers'].add(peer)
        if result > 0 and op in ('send', 'sendmsg', 'sendto', 'write'): s['sent'] += result
        if result > 0 and op in ('recv', 'recvmsg', 'recvfrom', 'read'):
            s['recv'] += result
            if peer: s['datagrams_in'] += 1
    return out


def check(route, text, exit_code, stopped):
    lines = text.splitlines()
    socks = sockets(lines)
    results = []
    for label, rx in route['expect']:
        hit = next((l for l in lines if rx.search(l)), None)
        results.append({'kind': 'expect', 'label': label, 'ok': hit is not None, 'detail': hit[:200] if hit else 'no such line'})
    for label, rx, need in route['traffic']:
        got = sum(s['recv'] for s in socks if any(rx.search(p) for p in s['peers']))
        results.append({'kind': 'traffic', 'label': label, 'ok': got >= need, 'detail': f'{got} bytes received (at least {need})'})
    for label, rx in route['reply']:
        got = sum(s['datagrams_in'] for s in socks if any(rx.search(p) for p in s['peers']))
        results.append({'kind': 'reply', 'label': label, 'ok': got > 0, 'detail': f'{got} datagrams received'})
    framed = FIRST_FRAME.search(text) is not None
    results.append({'kind': 'frame', 'label': 'game reached its first frame', 'ok': framed, 'detail': 'yes' if framed else f'not within {FIRST_FRAME_WAIT} s'})
    crash = next((l for l in lines if 'CRASH' in l), None)
    results.append({'kind': 'crash', 'label': 'no crash', 'ok': crash is None and (stopped or exit_code == 0),
                    'detail': crash[:200] if crash else (f'exit {exit_code} before the route ended' if not stopped and exit_code else 'none')})
    red = sorted({l.strip()[:200] for l in lines if NET_RED.search(l) and not l.startswith('[RED] launcher: the Nextendo agent')})
    results.append({'kind': 'red', 'label': 'no network [RED] line', 'ok': not red, 'detail': red[:20] or 'none'})
    account = any(re.search(r'op=acc\.available result=0x0 .*available=1', l) for l in lines)
    results.append({'kind': 'account', 'label': 'account available', 'ok': account, 'detail': 'yes' if account else 'no account (a Keychain dialog, or no Nextendo account)'})
    resolved = sorted({m.group(1) + ' -> ' + m.group(2) for l in lines for m in [re.match(r'^net: resolve host=(\S+) route=(\S+)', l)] if m})
    traffic = [{'peers': sorted(s['peers']), 'sent': s['sent'], 'recv': s['recv']} for s in socks if s['sent'] or s['recv']]
    return results, resolved, traffic


def main():
    ap = argparse.ArgumentParser(description='Unattended Nextendo online check of an installed Mac port.')
    ap.add_argument('title_id'); ap.add_argument('--work', required=True); ap.add_argument('--app'); ap.add_argument('--secs', type=float)
    ap.add_argument('--keep-save', action='store_true', help='play the route save in place instead of a copy')
    a = ap.parse_args()
    tid = a.title_id.upper()
    if not re.fullmatch('[0-9A-F]{16}', tid): die('the title ID is 16 hexadecimal digits')
    route_file = REPO / 'dm/games' / tid / 'online.tsv'
    if not route_file.is_file(): die(f'{route_file.relative_to(REPO)} does not exist: this game has no online route yet')
    route = read_route(route_file)
    secs = a.secs or route['secs']
    work = Path(a.work).expanduser().resolve()
    if work == REPO or REPO in work.parents: die('--work must be outside the repository')
    app = find_app(tid, a.app); exe = executable(app)
    run = work / 'runs' / datetime.datetime.now().strftime('%Y%m%d-%H%M%S'); (run / 'shots').mkdir(parents=True)
    if route['save'] == 'new': save = run / 'save'; save.mkdir()
    elif a.keep_save: save = work / route['save']
    else:
        src = work / route['save']
        if not src.is_dir(): die(f'the route save {src} does not exist')
        save = run / 'save'; shutil.copytree(src, save)
    ctl = run / 'ctl'; ctl.write_text('')
    env = {**os.environ, 'DM_LAUNCHER': '0', 'DM_WINDOW': '1', 'DM_WINDOW_TOP': '1', 'DM_WINDOW_SIZE': '480x270', 'DM_AUDIO': '0', 'DM_NETWORK': 'nextendo', 'DM_SAVE': str(save),
           'DM_TEMP': str(run / 'temp'), 'DM_CTL': str(ctl), 'DM_KEYS': route['keys'], 'DM_NET_TRACE': '2', 'DM_NEX_TRACE': '1',
           'DM_SSL_TRACE': '1', 'DM_ACCOUNT_TRACE': '1', 'DM_SAVED_CHOICES': '0'}
    (run / 'temp').mkdir()
    log = Path.home() / 'Library/Logs/nxnative' / f'{tid}.log'
    print(f'online_check: {app.name}, route {route_file.relative_to(REPO)}, {secs:g} s, run folder {run}', flush=True)
    t0 = time.monotonic(); start = None   # start: when the game's first frame appeared in the log
    p = subprocess.Popen([str(exe)], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, cwd=run)
    shots, stopped = sorted(route['shots']), False
    try:
        while p.poll() is None:
            if start is None:
                if FIRST_FRAME.search(log.read_text(errors='replace') if log.is_file() else ''): start = time.monotonic()
                elif time.monotonic() - t0 > FIRST_FRAME_WAIT: stopped = True; break
                time.sleep(0.5); continue
            now = time.monotonic() - start
            while shots and shots[0] <= now:
                with ctl.open('a') as f: f.write(f'shot {run / "shots" / f"{shots.pop(0):g}.png"}\n')
            if now >= secs: stopped = True; break
            time.sleep(0.2)
    finally:
        if p.poll() is None:
            p.send_signal(signal.SIGTERM)
            try: p.wait(10)
            except subprocess.TimeoutExpired: p.kill(); p.wait()
    text = log.read_text(errors='replace') if log.is_file() else ''
    (run / 'log.txt').write_text(text)
    results, resolved, traffic = check(route, text, p.returncode, stopped)
    ok = all(r['ok'] for r in results)
    report = {'schema': 'nxportstudio-online-check/1', 'title_id': tid, 'app': app.name, 'route': str(route_file.relative_to(REPO)),
              'date': datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds'), 'secs': round(time.monotonic() - t0, 1),
              'status': 'PASS' if ok else 'FAIL', 'results': results, 'resolved': resolved, 'traffic': traffic}
    (run / 'report.json').write_text(json.dumps(report, indent=1) + '\n')
    md = [f'# Online check: {app.name} — {report["status"]}', '', f'{report["date"]}, {report["secs"]} s, route `{report["route"]}`', '',
          '| Check | Result | Detail |', '|---|---|---|']
    md += [f'| {r["label"]} | {"ok" if r["ok"] else "FAIL"} | {r["detail"] if isinstance(r["detail"], str) else "; ".join(r["detail"])} |' for r in results]
    md += ['', 'Names resolved: ' + (', '.join(resolved) or 'none'), '']
    md += [f'- {", ".join(t["peers"]) or "(no peer)"}: sent {t["sent"]}, received {t["recv"]} bytes' for t in traffic]
    (run / 'report.md').write_text('\n'.join(md) + '\n')
    for r in results: print(f'  {"ok  " if r["ok"] else "FAIL"} {r["label"]}: {r["detail"] if isinstance(r["detail"], str) else "; ".join(r["detail"])}')
    print(f'online_check: {report["status"]} ({run / "report.md"})')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
