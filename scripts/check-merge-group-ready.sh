#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-merge-group-ready.sh [REPO_ROOT] — every workflow that produces a check the
# CI gate requires must run FOR REAL on a GitHub merge-queue commit.
#
# Why. The estate's merge guard is a GitHub merge queue. A queue entry is tested on a
# `merge_group` event; a workflow without that trigger never starts, so its required
# check never reports and the gate fails the entry after its wait ("never reported").
# The opposite failure is quieter: a workflow that DOES trigger but whose required job
# carries an `if:` keyed on `pull_request` is SKIPPED on the queue commit, and a skipped
# required job reports as passing. This check finds both before a queue exists to find
# them.
#
# The required checks are read from the repo deed's `(ci-gate (check :job … :workflow …))`
# clause (the same clause scripts/ci-gate-drift.sh compares with the suite's profile), so
# a check added to the gate is covered without editing this script. The template seeds every
# minted repository and any workflow may become a required check there, so the rules below
# apply to EVERY workflow that runs on pull_request, not only the gate-required ones (R2 alone
# is about the gate-required jobs). For each such workflow file:
#
#   R1 trigger    `on.merge_group` is present; if it names `types`, `checks_requested` is one;
#                 and it carries no `paths`, `paths-ignore` or `branches` filter (GitHub does
#                 not support them on merge_group). The one exemption is a line in
#                 .machine_readable/merge-group-allow.txt (`<workflow file> <reason>`, reason
#                 mandatory): a PR-only workflow on purpose, such as an automation that produces no
#                 check or a stamped copy waiting on its source. A gate-required workflow cannot be
#                 exempted, and an entry whose workflow now triggers on merge_group is stale: both fail.
#   R2 no skip    no job that produces a gate-required check, and no job it `needs`, evaluates
#                 its `if:` to false on a merge_group event. The expression is evaluated, not
#                 pattern-matched, with `github.event_name == 'merge_group'` and the queue ref;
#                 a context the evaluator does not know makes the result unknown, and only a
#                 PROVABLE skip is reported (the limit of a static check, stated here).
#   R3 concurrency a `concurrency.group` that uses a PR-only context (`github.head_ref`,
#                 `github.event.pull_request.number`, …) must also use `github.ref`, `github.sha`
#                 or `github.run_id`: on a queue commit the PR-only value is empty, every queue
#                 entry would share one group, and `cancel-in-progress` would cancel them.
#   R4 diff base  a diff base read from the pull_request payload (`pull_request.base.sha`,
#                 `github.base_ref`, `github.event.before`) must also name `merge_group.*`
#                 on the same line, and `pull_request.head.sha` needs a `|| github.sha` or
#                 `merge_group.head_sha` fallback; otherwise the range on a queue commit is empty.
#
# Also printed, as a NOTE and never a failure: every job in ANY workflow that triggers on
# merge_group and would skip there. Those are a deliberate choice (a badge published only
# from a push to main) only if no required check hangs on them; R2 is the part that fails.
#
#   check-merge-group-ready.sh [REPO_ROOT]            check a tree (default: .)
#   check-merge-group-ready.sh --if-result EXPR         print true | false | unknown for the
#                                                     expression EXPR on a merge_group event
#
# Exit: 0 ready | 1 a violation | 2 setup error (no deed, no ci-gate clause, no bun)
set -euo pipefail

if [ "${1:-}" != "--if-result" ]; then
  REPO_ROOT="${1:-.}"
  [ -d "$REPO_ROOT" ] || { echo "check-merge-group-ready: repo directory '$REPO_ROOT' does not exist" >&2; exit 2; }
fi
command -v bun >/dev/null 2>&1 || { echo "check-merge-group-ready: bun is required to parse workflow YAML" >&2; exit 2; }

exec bun run - "$@" <<'JS'
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join, resolve } from "node:path";

// ---------------------------------------------------------------------------
// A three-valued evaluator for the subset of the Actions expression language
// that job `if:` conditions use. true / false / null (unknown).
// ---------------------------------------------------------------------------

const QUEUE_REF = "refs/heads/gh-readonly-queue/main/pr-1-0000000000000000000000000000000000000000";
const KNOWN = {
  "github.event_name": "merge_group",
  "github.ref": QUEUE_REF,
  "github.ref_name": QUEUE_REF.replace("refs/heads/", ""),
};

function tokenize(src) {
  const out = [];
  let i = 0;
  while (i < src.length) {
    const c = src[i];
    if (/\s/.test(c)) { i += 1; continue; }
    if (c === "'") {
      let j = i + 1, s = "";
      while (j < src.length) {
        if (src[j] === "'" && src[j + 1] === "'") { s += "'"; j += 2; continue; }
        if (src[j] === "'") break;
        s += src[j]; j += 1;
      }
      if (j >= src.length) throw new Error("unterminated string");
      out.push({ t: "str", v: s }); i = j + 1; continue;
    }
    const two = src.slice(i, i + 2);
    if (two === "&&" || two === "||" || two === "==" || two === "!=") { out.push({ t: two }); i += 2; continue; }
    if (c === "!" || c === "(" || c === ")") { out.push({ t: c }); i += 1; continue; }
    const m = /^[A-Za-z_][A-Za-z0-9_.\-\[\]'*]*(\(\))?/.exec(src.slice(i));
    if (m) { out.push({ t: "id", v: m[0] }); i += m[0].length; continue; }
    const n = /^[0-9.]+/.exec(src.slice(i));
    if (n) { out.push({ t: "num", v: n[0] }); i += n[0].length; continue; }
    throw new Error(`unexpected character ${JSON.stringify(c)}`);
  }
  return out;
}

// Values are { k: "bool"|"str"|"unknown", v }.
// "falsy" and "truthy" are values whose exact content is unknown but whose truthiness is known
// (`unknown && false` is some falsy value). Comparing one with anything is unknown.
const U = { k: "unknown" };
const FALSY = { k: "falsy" };
const TRUTHY = { k: "truthy" };
const truthy = (x) => (x.k === "unknown" ? null : x.k === "falsy" ? false : x.k === "truthy" ? true : x.k === "null" ? false : x.k === "bool" ? x.v : x.k === "num" ? x.v !== 0 && !Number.isNaN(x.v) : x.k === "str" ? x.v !== "" : true);
// Actions equality: values of one type compare as themselves (strings case-insensitively); values of
// different types are both coerced to numbers (null 0, false 0, true 1, "" 0, an unparseable string NaN).
const toNum = (x) => (x.k === "null" ? 0 : x.k === "bool" ? (x.v ? 1 : 0) : x.k === "num" ? x.v : x.v.trim() === "" ? 0 : Number(x.v));
const looseEq = (l, r) => {
  if (l.k === r.k && l.k === "str") return l.v.toLowerCase() === r.v.toLowerCase();
  if (l.k === r.k && l.k === "null") return true;
  if (l.k === r.k) return l.v === r.v;
  const a = toNum(l), b = toNum(r);
  return !Number.isNaN(a) && !Number.isNaN(b) && a === b;
};

function evalIf(raw) {
  let src = String(raw).trim();
  const wrapped = /^\$\{\{([\s\S]*)\}\}$/.exec(src);
  if (wrapped) src = wrapped[1].trim();
  // A step or job `if:` with embedded `${{ }}` pieces is not a pure expression.
  if (src.includes("${{")) return null;
  const toks = tokenize(src);
  let p = 0;
  const peek = () => toks[p];
  const eat = (t) => { if (peek()?.t !== t) throw new Error(`expected ${t}`); p += 1; };
  // As in Actions, `a || b` is a when a is truthy and b otherwise; `a && b` is a when a is falsy and b
  // otherwise. They yield an OPERAND, not a boolean, so a later comparison sees the real value.
  function parseOr() {
    let l = parseAnd();
    while (peek()?.t === "||") {
      p += 1;
      const r = parseAnd();
      const a = truthy(l), b = truthy(r);
      if (a === false) l = r;
      else if (a === null) l = b === true ? TRUTHY : U; // a unknown: it is a (if truthy) or r: truthy only if r is
    }
    return l;
  }
  function parseAnd() {
    let l = parseEq();
    while (peek()?.t === "&&") {
      p += 1;
      const r = parseEq();
      const a = truthy(l), b = truthy(r);
      if (a === true) l = r;
      else if (a === null) l = b === false ? FALSY : U; // a unknown: it is a (if falsy) or r: falsy only if r is
    }
    return l;
  }
  function parseEq() {
    let l = parseUnary();
    while (peek()?.t === "==" || peek()?.t === "!=") {
      const op = toks[p].t; p += 1;
      const r = parseUnary();
      if (["unknown", "falsy", "truthy"].includes(l.k) || ["unknown", "falsy", "truthy"].includes(r.k)) { l = U; continue; }
      const eq = looseEq(l, r);
      l = { k: "bool", v: op === "==" ? eq : !eq };
    }
    return l;
  }
  function parseUnary() {
    if (peek()?.t === "!") {
      p += 1;
      const x = parseUnary();
      const b = truthy(x);
      return b === null ? U : { k: "bool", v: !b };
    }
    return parsePrimary();
  }
  function parsePrimary() {
    const t = peek();
    if (!t) throw new Error("unexpected end");
    if (t.t === "(") { p += 1; const v = parseOr(); eat(")"); return v; }
    p += 1;
    if (t.t === "str") return { k: "str", v: t.v };
    if (t.t === "num") return { k: "num", v: Number(t.v) };
    if (t.t === "id") {
      if (t.v === "true") return { k: "bool", v: true };
      if (t.v === "false") return { k: "bool", v: false };
      if (t.v === "null") return { k: "null" };
      if (t.v === "always()" || t.v === "success()") return { k: "bool", v: true };
      if (t.v === "cancelled()") return { k: "bool", v: false };
      if (t.v.endsWith("()")) return U; // failure() and the rest: not provable either way
      return Object.hasOwn(KNOWN, t.v) ? { k: "str", v: KNOWN[t.v] } : U;
    }
    throw new Error(`unexpected token ${t.t}`);
  }
  const v = parseOr();
  if (p !== toks.length) throw new Error("trailing tokens");
  return truthy(v);
}

/** true | false | null (unknown); a missing `if:` is true. Throws on an unparseable one. */
function jobCondition(job) {
  if (job.if === undefined || job.if === null) return true;
  if (typeof job.if === "boolean") return job.if;
  return evalIf(job.if);
}

if (process.argv[2] === "--if-result") {
  const r = evalIf(process.argv[3] ?? "");
  console.log(r === null ? "unknown" : String(r));
  process.exit(0);
}

// ---------------------------------------------------------------------------
// The check
// ---------------------------------------------------------------------------

const root = resolve(process.argv[2] ?? ".");
let errors = 0;
const fail = (m) => { console.error(`FAIL: ${m}`); errors += 1; };
const pass = (m) => console.log(`  PASS: ${m}`);

// 1. The deed's (ci-gate …) clause: balanced-paren slice, strings and `;` comments skipped.
const deeds = readdirSync(root).filter((f) => f.endsWith("_chora.deed"));
if (deeds.length !== 1) {
  console.error(`check-merge-group-ready: expected one *_chora.deed at the root, found ${deeds.length}`);
  process.exit(2);
}
const deedText = readFileSync(join(root, deeds[0]), "utf8");
// Slice a clause out of the deed: find its start, then walk to the matching paren.
function sliceClause(text, name) {
  let i = 0;
  const skip = () => {
    const c = text[i];
    if (c === ";") { while (i < text.length && text[i] !== "\n") i += 1; return true; }
    if (c === '"') { i += 1; while (i < text.length && text[i] !== '"') i += text[i] === "\\" ? 2 : 1; i += 1; return true; }
    return false;
  };
  let start = -1;
  while (i < text.length) {
    if (skip()) continue;
    if (text[i] === "(" && text.startsWith(`(${name}`, i) && /[\s)]/.test(text[i + name.length + 1] ?? " ")) { start = i; break; }
    i += 1;
  }
  if (start === -1) return null;
  let depth = 0;
  i = start;
  while (i < text.length) {
    if (skip()) continue;
    if (text[i] === "(") depth += 1;
    else if (text[i] === ")") { depth -= 1; if (depth === 0) return text.slice(start, i + 1); }
    i += 1;
  }
  return null;
}

const gate = sliceClause(deedText, "ci-gate");
if (gate === null) {
  console.error("check-merge-group-ready: the deed has no (ci-gate …) clause, so there are no required checks to check");
  process.exit(2);
}
const checks = [...gate.matchAll(/\(check\s+:job\s+"((?:[^"\\]|\\.)*)"\s+:workflow\s+"((?:[^"\\]|\\.)*)"\s*\)/g)]
  .map((m) => ({ job: m[1], workflow: m[2] }));
if (checks.length === 0) {
  console.error("check-merge-group-ready: the (ci-gate …) clause names no (check :job … :workflow …)");
  process.exit(2);
}
const byWorkflow = new Map();
for (const c of checks) byWorkflow.set(c.workflow, [...(byWorkflow.get(c.workflow) ?? []), c.job]);
const parse = (path) => Bun.YAML.parse(readFileSync(path, "utf8"));
const onOf = (doc) => doc?.on ?? doc?.true;
const triggers = (doc) => {
  const on = onOf(doc);
  return typeof on === "string" ? [on] : Array.isArray(on) ? on.map(String) : on && typeof on === "object" ? Object.keys(on) : [];
};

// The exemption list: .machine_readable/merge-group-allow.txt, one `<workflow file> <reason>` per line.
// A workflow here is a PR-only workflow on purpose; the reason is mandatory.
const allowPath = join(root, ".machine_readable/merge-group-allow.txt");
const allow = new Map();
if (existsSync(allowPath)) {
  readFileSync(allowPath, "utf8").split("\n").forEach((line, i) => {
    const l = line.trim();
    if (!l || l.startsWith("#")) return;
    const m = /^(\S+\.ya?ml)\s+(\S.*)$/.exec(l);
    if (!m) { fail(`.machine_readable/merge-group-allow.txt:${i + 1}: expected "<workflow file> <reason>", the reason is mandatory: ${l}`); return; }
    allow.set(m[1], m[2]);
  });
}
const gateRequired = new Set(byWorkflow.keys());
// Every other workflow that runs on a pull request is covered too: the template seeds every minted
// repository, and any of them can become a required check there.
const wfDir = join(root, ".github/workflows");
for (const file of readdirSync(wfDir).filter((x) => /\.ya?ml$/.test(x)).sort()) {
  const rel = `.github/workflows/${file}`;
  if (byWorkflow.has(rel)) continue;
  let parsed;
  try { parsed = Bun.YAML.parse(readFileSync(join(wfDir, file), "utf8")); } catch { continue; } // an unparseable workflow is the validators' to report
  const tr = triggers(parsed);
  if (tr.includes("pull_request") || tr.includes("pull_request_target")) byWorkflow.set(rel, []);
}


const jobDisplayName = (id, job) => String(job?.name ?? id);

// Jobs of a workflow that carry the required check names (a job's `name:` or its id).
// The job ids that produce one required check: a job whose `name:` or id is the check, or, for a
// reusable-workflow caller, whose name is the prefix of `<caller job> / <called job>`.
function jobIdsFor(doc, wanted) {
  const ids = [];
  for (const [id, job] of Object.entries(doc.jobs ?? {})) {
    const display = jobDisplayName(id, job);
    if (wanted === display || wanted === id || wanted.startsWith(`${display} / `)) ids.push(id);
  }
  return ids;
}
const requiredJobIds = (doc, wanted) => [...new Set(wanted.flatMap((w) => jobIdsFor(doc, w)))];

function skippedOnQueue(doc) {
  // job id -> { skipped: bool, why }
  const memo = new Map();
  const jobs = doc.jobs ?? {};
  const visit = (id, stack = []) => {
    if (memo.has(id)) return memo.get(id);
    if (stack.includes(id)) return { skipped: false };
    const job = jobs[id] ?? {};
    let cond;
    try { cond = jobCondition(job); } catch (e) { cond = null; }
    let verdict = { skipped: false };
    if (cond === false) verdict = { skipped: true, why: `its if: (${String(job.if).trim()}) is false on a merge_group event` };
    else {
      const text = typeof job.if === "string" ? job.if : "";
      const survivesSkippedNeeds = /\balways\(\)|!\s*cancelled\(\)|\bfailure\(\)/.test(text);
      const needs = [job.needs].flat().filter(Boolean);
      if (!survivesSkippedNeeds) {
        for (const n of needs) {
          const v = visit(n, [...stack, id]);
          if (v.skipped) { verdict = { skipped: true, why: `it needs ${n}, which is skipped (${v.why})` }; break; }
        }
      }
    }
    memo.set(id, verdict);
    return verdict;
  };
  for (const id of Object.keys(jobs)) visit(id);
  return memo;
}

console.log(`check-merge-group-ready: ${checks.length} gate-required check(s) in ${gateRequired.size} workflow file(s) (from ${deeds[0]}), plus ${byWorkflow.size - gateRequired.size} other pull_request workflow(s)`);

for (const [rel, wantedJobs] of byWorkflow) {
  const path = join(root, rel);
  console.log(`\n${rel}  (${wantedJobs.length ? wantedJobs.join("; ") : "not gate-required"})`);
  if (!existsSync(path)) { fail(`${rel}: the deed's ci-gate clause names a workflow that does not exist`); continue; }
  const required_ = gateRequired.has(rel);
  const allowReason = allow.get(rel.replace(/^\.github\/workflows\//, ""));
  let doc;
  try { doc = parse(path); } catch (e) { fail(`${rel}: not parseable YAML (${e.message})`); continue; }
  const text = readFileSync(path, "utf8");

  // R1
  const on = onOf(doc);
  const mg = on && typeof on === "object" && !Array.isArray(on) && Object.hasOwn(on, "merge_group");
  const listed = Array.isArray(on) && on.map(String).includes("merge_group");
  if (!mg && !listed) {
    if (allowReason !== undefined && !required_) pass(`${rel}: PR-only on purpose (${allowReason})`);
    else if (required_) fail(`${rel}:1: no merge_group trigger, so this required check never starts on a queue commit and the gate fails the entry as "never reported"${allowReason !== undefined ? " (a gate-required workflow cannot be exempted)" : ""}`);
    else fail(`${rel}:1: runs on pull_request but has no merge_group trigger: if it becomes a required check it stalls the queue ("never reported"). Add merge_group: types: [checks_requested], or list it in .machine_readable/merge-group-allow.txt with a reason`);
  } else {
    if (allowReason !== undefined) fail(`${rel}: listed in .machine_readable/merge-group-allow.txt but it now triggers on merge_group: remove the stale entry`);
    const cfg = mg ? on.merge_group : null;
    const types = cfg && typeof cfg === "object" ? cfg.types : undefined;
    const bad = [];
    if (types !== undefined && !(Array.isArray(types) ? types : [types]).map(String).includes("checks_requested")) bad.push(`types ${JSON.stringify(types)} lacks checks_requested`);
    if (cfg && typeof cfg === "object") for (const k of ["paths", "paths-ignore", "branches", "branches-ignore"]) if (Object.hasOwn(cfg, k)) bad.push(`a ${k} filter (not supported on merge_group)`);
    if (bad.length) fail(`${rel}: merge_group is misconfigured: ${bad.join("; ")}`);
    else pass(`${rel}: triggers on merge_group`);
  }

  // A workflow that is PR-only on purpose never sees a queue commit: R2 to R4 do not apply to it.
  if (allowReason !== undefined && !required_ && !mg && !listed) continue;

  // R2
  const required = requiredJobIds(doc, wantedJobs);
  // Every required check needs its own job: one that was removed or renamed would never report on a queue commit.
  for (const w of wantedJobs) if (jobIdsFor(doc, w).length === 0) fail(`${rel}: no job produces the required check ${JSON.stringify(w)}; it would never report on a queue commit`);
  const skip = skippedOnQueue(doc);
  let r2 = true;
  for (const id of required) {
    const v = skip.get(id);
    if (v?.skipped) { fail(`${rel}: job ${id} produces a required check but ${v.why}: a skipped required job reports as passing`); r2 = false; }
  }
  if (wantedJobs.length > 0 && r2 && required.length) pass(`${rel}: no required job can skip on a queue commit (${required.join(", ")})`);

  // R3
  const groups = [];
  if (doc.concurrency) groups.push(typeof doc.concurrency === "string" ? doc.concurrency : doc.concurrency.group);
  for (const job of Object.values(doc.jobs ?? {})) if (job?.concurrency) groups.push(typeof job.concurrency === "string" ? job.concurrency : job.concurrency.group);
  let r3 = true;
  for (const g of groups.filter(Boolean).map(String)) {
    const prOnly = /github\.head_ref|github\.base_ref|github\.event\.pull_request\.|github\.event\.number/.test(g);
    const unique = /github\.ref\b|github\.ref_name\b|github\.sha\b|github\.run_id\b/.test(g);
    if (prOnly && !unique) { fail(`${rel}: concurrency group ${JSON.stringify(g)} is keyed on a pull_request-only value; on a queue commit it is empty, so every queue entry shares one group`); r3 = false; }
  }
  if (r3) pass(`${rel}: concurrency is not keyed on a pull_request-only value`);

  // R4: lines are numbered as in the file; comment lines are not code. A diff base read from
  // the pull_request payload is fine when the same env block (within 6 lines) also reads the
  // merge_group payload, as secret-scanner.yml does (PR_BASE_SHA beside MG_BASE_SHA).
  let r4 = true;
  const lines = text.split("\n");
  const isCode = (l) => !/^\s*#/.test(l);
  const nearMergeGroup = (idx) => lines.slice(Math.max(0, idx - 6), idx + 7).some((l) => isCode(l) && /github\.event\.merge_group\./.test(l));
  lines.forEach((line, idx) => {
    if (!isCode(line)) return;
    const n = idx + 1;
    const usesBase = /github\.event\.pull_request\.base\.sha|github\.base_ref|github\.event\.before/.test(line);
    if (usesBase && !/merge_group\./.test(line) && !nearMergeGroup(idx)) { fail(`${rel}:${n}: a diff base read from the pull_request payload has no merge_group.base_sha/base_ref alternative: ${line.trim()}`); r4 = false; }
    if (/github\.event\.pull_request\.head\.sha/.test(line) && !/\|\|\s*github\.sha|merge_group\.head_sha/.test(line) && !nearMergeGroup(idx)) { fail(`${rel}:${n}: pull_request.head.sha with no github.sha fallback: ${line.trim()}`); r4 = false; }
  });
  if (r4) pass(`${rel}: no diff base or head is read from the pull_request payload alone`);
}

// NOTE: every job that triggers on merge_group and would skip there, in any workflow.
const notes = [];
for (const f of readdirSync(join(root, ".github/workflows")).filter((x) => x.endsWith(".yml"))) {
  let doc;
  try { doc = parse(join(root, ".github/workflows", f)); } catch { continue; }
  const on = onOf(doc);
  const hasMg = (on && typeof on === "object" && !Array.isArray(on) && Object.hasOwn(on, "merge_group")) || (Array.isArray(on) && on.map(String).includes("merge_group"));
  if (!hasMg) continue;
  for (const [id, v] of skippedOnQueue(doc)) if (v.skipped) notes.push(`${f}:${id}`);
}
notes.sort(); // directory order differs between machines; the list must not
console.log(`\nSKIPS-ON-MERGE-GROUP: ${notes.length ? notes.join(" ") : "(none)"}`);

if (errors) {
  console.error(`\ncheck-merge-group-ready: ${errors} violation(s)`);
  process.exit(1);
}
console.log("\ncheck-merge-group-ready: every gate-required workflow runs for real on a queue commit");
JS
