#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
"""sabotage-on-pr-check [repo-root] | --self-test

A sabotage that never runs on a pull request is found one merge train later (omx-clap-core: the global-at-start arm of
test-jack-xruns-sabotage survived from #306 until a train ran it). Owner ruling 2026-12-09: sabotage runs on pull requests.
This reads every workflow of the calling repository and refuses a sabotage job or step whose own condition, or whose
job's, is FALSE when github.event_name is pull_request. "Sabotage" is a job id or name, or a step name, id, run or uses,
that contains the word. A condition is evaluated three-valued with github.event_name = 'pull_request': what it cannot know
(needs.*, vars.*, github.base_ref) is unknown and never refuses; only a definite false does.
Exit 0 clean, 1 a hit (each file:line named), 2 nothing to read (an empty check proves nothing)."""
import os, re, sys
import yaml

U = None  # unknown

TOK = re.compile(r"\s*(?:(?P<str>'(?:[^']|'')*')|(?P<op>==|!=|&&|\|\||[!(),])|(?P<id>[A-Za-z_][\w.\-*]*)|(?P<num>\d+(?:\.\d+)?))")


def tokens(s):
    out, i = [], 0
    s = s.strip()
    while i < len(s):
        m = TOK.match(s, i)
        if not m:
            return None
        i = m.end()
        k = m.lastgroup
        v = m.group(k)
        out.append((k, v[1:-1].replace("''", "'") if k == "str" else v))
    return out


class P:
    def __init__(s, t, ev):
        s.t, s.i, s.ev = t, 0, ev

    def peek(s):
        return s.t[s.i] if s.i < len(s.t) else (None, None)

    def eat(s):
        s.i += 1
        return s.t[s.i - 1]

    def expr(s):
        v = s.and_()
        while s.peek() == ("op", "||"):
            s.eat()
            r = s.and_()
            v = True if (v is True or r is True) else (U if (v is U or r is U) else False)
        return v

    def and_(s):
        v = s.eq()
        while s.peek() == ("op", "&&"):
            s.eat()
            r = s.eq()
            v = False if (v is False or r is False) else (U if (v is U or r is U) else True)
        return v

    def eq(s):
        v = s.un()
        while s.peek() in (("op", "=="), ("op", "!=")):
            op = s.eat()[1]
            r = s.un()
            if v is U or r is U:
                v = U
            else:
                e = str(v).lower() == str(r).lower()
                v = e if op == "==" else not e
        return v

    def un(s):
        if s.peek() == ("op", "!"):
            s.eat()
            v = s.un()
            return U if v is U else (not v)
        return s.atom()

    def atom(s):
        k, v = s.eat()
        if k == "str":
            return v
        if k == "num":
            return v
        if k == "op" and v == "(":
            r = s.expr()
            s.eat()
            return r
        if k == "id":
            if s.peek() == ("op", "("):
                s.eat()
                args = []
                if s.peek() != ("op", ")"):
                    args.append(s.expr())
                    while s.peek() == ("op", ","):
                        s.eat()
                        args.append(s.expr())
                s.eat()
                if v.lower() == "startswith" and len(args) == 2 and U not in args:
                    return str(args[0]).lower().startswith(str(args[1]).lower())
                if v.lower() == "success" or v.lower() == "always":
                    return True
                return U
            if v == "github.event_name":
                return s.ev
            if v in ("true", "false"):
                return v == "true"
            return U
        raise ValueError("bad expression")


def holds(cond, ev="pull_request"):
    """True, False or U (unknown) for a workflow `if` with github.event_name = ev."""
    if cond is None:
        return True
    if isinstance(cond, bool):
        return cond
    s = str(cond).strip()
    m = re.fullmatch(r"\$\{\{(.*)\}\}", s, re.S)
    if m:
        s = m.group(1)
    try:
        t = tokens(s)
        if t is None:
            return U
        p = P(t, ev)
        v = p.expr()
        if p.i != len(t):
            return U
    except Exception:
        return U
    if v is U:
        return U
    if isinstance(v, str):
        return v not in ("", "0", "false")
    return bool(v)


WORD = re.compile(r"sabotag", re.I)


def is_sabotage_step(st):
    return any(WORD.search(str(st.get(k, ""))) for k in ("name", "id", "run", "uses"))


def line_of(text, needle, start=0):
    i = text.find(needle, start)
    return text.count("\n", 0, i) + 1 if i >= 0 else 1


def scan(path, text):
    hits = []
    try:
        doc = yaml.safe_load(text)
    except Exception as e:
        return ["%s: not YAML: %s" % (path, e)]
    jobs = (doc or {}).get("jobs") or {}
    if not isinstance(jobs, dict):
        return hits
    for jid, job in jobs.items():
        if not isinstance(job, dict):
            continue
        jhead = re.search(r"^  %s:\s*$" % re.escape(str(jid)), text, re.M)
        jstart = jhead.start() if jhead else 0
        jline = text.count("\n", 0, jstart) + 1
        job_is = bool(WORD.search(str(jid)) or WORD.search(str(job.get("name", ""))))
        jcond = job.get("if")
        jfalse = holds(jcond) is False
        steps = job.get("steps") or []
        sab_steps = [st for st in steps if isinstance(st, dict) and is_sabotage_step(st)]
        if jfalse and (job_is or sab_steps):
            hits.append("%s:%d: job %s runs a sabotage but its condition is false on a pull request: if: %s" % (path, line_of(text, "if:", jstart) if jhead else jline, jid, jcond))
        if jfalse:
            continue
        for st in sab_steps:
            scond = st.get("if")
            if holds(scond) is False:
                nm = st.get("name") or st.get("id") or st.get("run") or st.get("uses")
                at = text.find(str(nm).splitlines()[0], jstart) if nm else -1
                ln = text.count("\n", 0, at) + 1 if at >= 0 else jline
                m = re.search(r"if:[^\n]*", text[at:]) if at >= 0 else None
                if m:
                    ln = text.count("\n", 0, at + m.start()) + 1
                hits.append("%s:%d: step '%s' in job %s runs a sabotage but its condition is false on a pull request: if: %s" % (path, ln, str(nm).splitlines()[0], jid, scond))
    return hits


def check(root):
    wf = os.path.join(root, ".github", "workflows")
    if not os.path.isdir(wf):
        print("sabotage-on-pr-check: no %s to check (refusing: an empty check proves nothing)" % wf, file=sys.stderr)
        return 2
    hits, n = [], 0
    for f in sorted(os.listdir(wf)):
        if f.endswith((".yml", ".yaml")):
            n += 1
            p = os.path.join(wf, f)
            hits += scan(os.path.relpath(p, root), open(p).read())
    if n == 0:
        print("sabotage-on-pr-check: no workflow in %s" % wf, file=sys.stderr)
        return 2
    for h in hits:
        print(h)
    if hits:
        print("sabotage-on-pr-check: %d sabotage(s) skipped on a pull request (owner ruling 2026-12-09: sabotage runs on pull requests; "
              "move slow sabotage to its own parallel job, never gate it)" % len(hits), file=sys.stderr)
        return 1
    print("sabotage-on-pr-check: %d workflow(s) read, no sabotage is skipped on a pull request" % n)
    return 0


# one planted workflow per arm: (name, expected hits, yaml)
ARMS = [
    ("clean-step", 0, "jobs:\n  t:\n    steps:\n      - name: The sabotage arms\n        run: make x-sabotage\n"),
    ("step-ne-pr", 1, "jobs:\n  t:\n    steps:\n      - name: The sabotage arms\n        if: github.event_name != 'pull_request'\n        run: make x-sabotage\n"),
    ("step-run-word", 1, "jobs:\n  t:\n    steps:\n      - name: arms\n        if: github.event_name != 'pull_request'\n        run: make test-sabotage\n"),
    ("step-eq-push", 1, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: github.event_name == 'push'\n        run: x\n"),
    ("step-wrapped", 1, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: ${{ github.event_name != 'pull_request' }}\n        run: x\n"),
    ("step-not-startswith", 1, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: ${{ !startsWith(github.event_name, 'pull_request') }}\n        run: x\n"),
    ("step-and-unknown", 1, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: (github.event_name != 'pull_request') && needs.a.outputs.b != '0'\n        run: x\n"),
    ("step-or-pr", 0, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: github.event_name == 'pull_request' || github.event_name == 'push'\n        run: x\n"),
    ("step-unknown-only", 0, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: needs.a.outputs.b != '0'\n        run: x\n"),
    ("step-base-ref", 0, "jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: github.base_ref == 'devel'\n        run: x\n"),
    ("job-id", 1, "jobs:\n  chain-sabotage:\n    if: github.event_name != 'pull_request'\n    steps:\n      - run: x\n"),
    ("job-name", 1, "jobs:\n  a:\n    name: the sabotage of the guards\n    if: github.event_name == 'push'\n    steps:\n      - run: x\n"),
    ("job-with-step", 1, "jobs:\n  t:\n    if: github.event_name != 'pull_request'\n    steps:\n      - name: sabotage\n        run: x\n"),
    ("job-clean", 0, "jobs:\n  chain-sabotage:\n    if: needs.checks.outputs.n != '0'\n    steps:\n      - run: x\n"),
    ("other-step-gated", 0, "jobs:\n  t:\n    steps:\n      - name: tsan\n        if: github.event_name != 'pull_request'\n        run: make tsan\n      - name: sabotage\n        run: x\n"),
    ("other-job-gated", 0, "jobs:\n  release:\n    if: github.event_name != 'pull_request'\n    steps:\n      - run: make release\n"),
]


def selftest():
    for name, want, y in ARMS:
        got = len(scan("%s.yml" % name, y))
        if got != want:
            print("sabotage-on-pr-check: self-test FAIL %s: %d hit(s), want %d" % (name, got, want), file=sys.stderr)
            return 1
    print("sabotage-on-pr-check: self-test green (%d planted arms)" % len(ARMS))
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(selftest())
    sys.exit(check(sys.argv[1] if len(sys.argv) > 1 else "."))
