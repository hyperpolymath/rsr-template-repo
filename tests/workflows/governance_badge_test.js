#!/usr/bin/env node
// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
//
// Hermetic tests for scripts/governance-badge.js: the state -> badge table, the
// "no false green" evidence rules, the staging step the Pages deployment is
// built from, and the proof that the helper no longer touches git or the
// network (owner ruling 2026-12-08: badges are published as a workflow
// artifact deployed to GitHub Pages, never written to a branch).
//
// There is deliberately NO mock GitHub API any more: the helper has no network
// code, and the suite runs it with no token and no API URL to show it needs
// neither. Every staged badge is also fed to scripts/check-ijson-jcs.sh
// --enforce, the estate's I-JSON (RFC 7493) / JCS (RFC 8785) gate.
//
// Runtime-agnostic on purpose: an ES module using node: builtins only, so it runs
// under the estate's first-choice runtime (Bun) and under Node >= 22.7, which is
// what makes the suite runnable outside CI. Spawn as: bun <this file> | node <this file>.

import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const REPO_DIR = resolve(dirname(fileURLToPath(import.meta.url)), "..", "..");
const HELPER = join(REPO_DIR, "scripts", "governance-badge.js");
const IJSON_CHECK = join(REPO_DIR, "scripts", "check-ijson-jcs.sh");
const RUNTIME = process.execPath;
const LABEL = "K9";
const DEST = "badges/k9.json";

// Canonical bytes: JCS key order (color, label, message, schemaVersion), no
// whitespace, one trailing newline. Written out by hand, not rendered, so the
// expectation is independent of the helper.
const SUCCESS_BADGE = '{"color":"brightgreen","label":"K9","message":"success","schemaVersion":1}\n';
const FAILURE_BADGE = '{"color":"red","label":"K9","message":"failure","schemaVersion":1}\n';
const SKIPPED_BADGE = '{"color":"lightgrey","label":"K9","message":"skipped","schemaVersion":1}\n';
const GREY_BADGE = '{"color":"lightgrey","label":"K9","message":"unavailable","schemaVersion":1}\n';
// What the helper wrote before the JCS change (and what the old inline jq wrote).
const LEGACY_ORDER_SUCCESS = '{"schemaVersion":1,"label":"K9","message":"success","color":"brightgreen"}\n';

// Structural failures: none of these may be accepted as lane evidence.
const INVALID_BADGES = [
    ["JSON null", "null\n"],
    ["JSON string", '"success"\n'],
    ["not JSON", "success\n"],
    ["empty file", ""],
    ["string schemaVersion", '{"color":"brightgreen","label":"K9","message":"success","schemaVersion":"1"}\n'],
    ["unsupported schemaVersion", '{"color":"brightgreen","label":"K9","message":"success","schemaVersion":2}\n'],
    ["another lane's label", '{"color":"brightgreen","label":"OTHER","message":"success","schemaVersion":1}\n'],
    ["missing label", '{"color":"brightgreen","message":"success","schemaVersion":1}\n'],
    ["empty message", '{"color":"brightgreen","label":"K9","message":"","schemaVersion":1}\n'],
    ["numeric message", '{"color":"brightgreen","label":"K9","message":1,"schemaVersion":1}\n'],
    ["missing color", '{"label":"K9","message":"success","schemaVersion":1}\n'],
    ["empty color", '{"color":"","label":"K9","message":"success","schemaVersion":1}\n'],
    ["numeric color", '{"color":1,"label":"K9","message":"success","schemaVersion":1}\n'],
    ["success painted red", '{"color":"red","label":"K9","message":"success","schemaVersion":1}\n'],
    ["failure painted green", '{"color":"brightgreen","label":"K9","message":"failure","schemaVersion":1}\n'],
    ["a message outside the table", '{"color":"brightgreen","label":"K9","message":"passing","schemaVersion":1}\n'],
    ["the pre-JCS key order", LEGACY_ORDER_SUCCESS],
    ["no trailing newline", SUCCESS_BADGE.trimEnd()],
    ["extra whitespace", SUCCESS_BADGE.replace(",", ", ")],
];

// ---------------------------------------------------------------------------
// Tiny test runner (the estate's Silence + Firing + Setup-error convention)
// ---------------------------------------------------------------------------

let passed = 0;
let failed = 0;
const failures = [];

async function test(name, fn) {
    try {
        await fn();
        passed += 1;
        console.log(`  PASS: ${name}`);
    } catch (err) {
        failed += 1;
        failures.push({ name, err });
        const detail = String(err?.message ? err.message : err).replace(/[\r\n]+/g, " ").slice(0, 400);
        console.log(`  FAIL: ${name}`);
        console.log(`        ${String(err?.message ? err.message : err).replaceAll("\n", "\n        ")}`);
        // Workflow commands are only interpreted on stdout.  // NOSONAR
        console.log(`::error::governance-badge test failed: ${name} - ${detail}`);
    }
}

function section(title) {
    console.log(`\n=== ${title} ===`);
}

function check(condition, message) {
    if (!condition) throw new Error(message);
}

function parseJson(text, what) {
    try {
        return JSON.parse(text);
    } catch (err) {
        throw new Error(`${what} is not valid JSON (${err.message}): ${JSON.stringify(String(text).slice(0, 200))}`);
    }
}

function equal(actual, expected, message) {
    if (actual !== expected) {
        throw new Error(`${message}\n  wanted: ${JSON.stringify(expected)}\n  got:    ${JSON.stringify(actual)}`);
    }
}

// ---------------------------------------------------------------------------
// Running the helper
// ---------------------------------------------------------------------------

// The helper must need no credential and no endpoint: none is inherited, and
// none is supplied. (The previous publisher needed GITHUB_TOKEN and an API URL.)
function baseEnv(extra = {}) {
    const env = { ...process.env, NO_COLOR: "1" };
    for (const name of ["GITHUB_API_URL", "GITHUB_TOKEN", "GH_TOKEN", "GITHUB_OUTPUT", "GITHUB_STEP_SUMMARY", "GITHUB_REPOSITORY"]) {
        delete env[name];
    }
    return Object.assign(env, extra);
}

function runSync(args, extraEnv = {}) {
    const result = spawnSync(RUNTIME, [HELPER, ...args], { env: baseEnv(extraEnv), encoding: "utf8", timeout: 60000 });
    return { code: result.status, stdout: result.stdout || "", stderr: result.stderr || "" };
}

const suite = [];
const defineSection = (title) => suite.push(() => section(title));
const defineTest = (name, fn) => suite.push(() => test(name, fn));
const runSuite = () => suite.reduce((previous, step) => previous.then(step), Promise.resolve());

function defineRenderingCases({ work }) {
    defineSection("1. State -> badge rendering is deterministic and total");

    defineTest("success renders brightgreen with the canonical bytes", () => {
        const out = runSync(["render", "--label", LABEL, "--state", "success"]);
        equal(out.code, 0, "render must exit 0");
        equal(out.stdout, SUCCESS_BADGE, "success badge bytes");
    });

    defineTest("failure renders red with the canonical bytes", () => {
        const out = runSync(["render", "--label", LABEL, "--state", "failure"]);
        equal(out.code, 0, "render must exit 0");
        equal(out.stdout, FAILURE_BADGE, "failure badge bytes");
    });

    for (const state of ["skipped", "cancelled", "unavailable", "unknown"]) {
        defineTest(`${state} renders lightgrey`, () => {
            const out = runSync(["render", "--label", LABEL, "--state", state]);
            equal(out.code, 0, "render must exit 0");
            const badge = parseJson(out.stdout, "render output");
            equal(badge.message, state, "message echoes the state");
            equal(badge.color, "lightgrey", `${state} must be lightgrey`);
            equal(badge.schemaVersion, 1, "schemaVersion is preserved");
            equal(badge.label, LABEL, "label is preserved");
        });
    }

    for (const raw of ["timed_out", "neutral", "action_required", "", "SUCCEEDED", "green", "__proto__", "constructor", "toString"]) {
        defineTest(`unrecognised lane result ${JSON.stringify(raw)} becomes unknown/lightgrey`, () => {
            const out = runSync(["render", "--label", LABEL, "--state", raw]);
            equal(out.code, 0, "render must exit 0");
            const badge = parseJson(out.stdout, "render output");
            equal(badge.message, "unknown", "unrecognised states are never echoed as success");
            equal(badge.color, "lightgrey", "unrecognised states are grey");
        });
    }

    defineTest("rendering is byte-stable across invocations", () => {
        const a = runSync(["render", "--label", LABEL, "--state", "skipped"]);
        const b = runSync(["render", "--label", LABEL, "--state", "skipped"]);
        equal(a.stdout, b.stdout, "same input must produce the same bytes");
        equal(a.stdout, SKIPPED_BADGE, "skipped badge bytes");
    });

    for (const [raw, expected] of [[" SUCCESS \t", SUCCESS_BADGE], ["\nFaIlUrE\r", FAILURE_BADGE]]) {
        defineTest(`render normalises surrounding whitespace and case in ${JSON.stringify(raw)}`, () => {
            const out = runSync(["render", "--label", LABEL, "--state", raw]);
            equal(out.code, 0, out.stderr);
            equal(out.stdout, expected, "normalised states retain canonical bytes");
        });
    }

    defineTest("render --out writes canonical bytes without mixing in its log", () => {
        const target = join(work, "rendered.json");
        const out = runSync(["render", "--label=K9", "--state=success", "--out", target]);
        equal(out.code, 0, out.stderr);
        equal(readFileSync(target, "utf8"), SUCCESS_BADGE, "file contains only the canonical badge");
        check(out.stdout.includes("rendered"), "the log reports the file write");
    });

    for (const label of ["A", "A".repeat(32)]) {
        defineTest(`render accepts the ${label.length}-character label boundary`, () => {
            const out = runSync(["render", "--label", label, "--state", "success"]);
            equal(out.code, 0, out.stderr);
            equal(parseJson(out.stdout, "render output").label, label, "the label is preserved");
        });
    }

    for (const label of ["", "A".repeat(33), "-K9", "K9\n::error::forged"]) {
        defineTest(`render rejects unsafe label ${JSON.stringify(label)}`, () => {
            const out = runSync(["render", "--label", label, "--state", "success"]);
            equal(out.code, 2, "invalid labels are usage errors");
            check(!out.stderr.split("\n").some((line) => line.startsWith("::error::")), "input cannot forge a diagnostic line");
        });
    }
}

// ---------------------------------------------------------------------------
// stage: the Pages route
// ---------------------------------------------------------------------------

// stageArgs - the arguments the workflow passes, with the out dir and artifact
// of one test.
function stageArgs(laneResult, artifact, outDir, extra = []) {
    return ["stage", "--label", LABEL, "--lane-result", laneResult, "--artifact", artifact, "--out-dir", outDir, "--path", DEST, ...extra];
}

function ijsonCheck(dir) {
    const r = spawnSync("bash", [IJSON_CHECK, "--enforce", dir], { encoding: "utf8", timeout: 60000 });
    return { code: r.status, out: `${r.stdout || ""}${r.stderr || ""}` };
}

function defineStageCases({ work, artifact, missingArtifact, goodArtifact, failureArtifact }) {
    let n = 0;
    const fresh = () => join(work, `site-${(n += 1)}`);
    const staged = (outDir) => readFileSync(join(outDir, DEST), "utf8");

    defineSection("2. stage writes the badge a Pages artifact is built from");

    for (const [state, expected] of [["failure", FAILURE_BADGE], ["skipped", SKIPPED_BADGE]]) {
        defineTest(`a ${state} lane stages the ${state} badge without reading any artifact`, () => {
            const out = fresh();
            const r = runSync(stageArgs(state, missingArtifact, out));
            equal(r.code, 0, r.stderr);
            equal(staged(out), expected, `${state} badge bytes`);
        });
    }

    for (const state of ["cancelled", "unavailable", "timed_out", "neutral", "", "__proto__"]) {
        defineTest(`lane result ${JSON.stringify(state)} stages a lightgrey badge`, () => {
            const out = fresh();
            const r = runSync(stageArgs(state, missingArtifact, out));
            equal(r.code, 0, r.stderr);
            const badge = parseJson(staged(out), "staged badge");
            equal(badge.color, "lightgrey", "never green or red for a lane that did not report");
            check(badge.message !== "success", "never success");
        });
    }

    defineTest("a success lane with the canonical success artifact stages brightgreen", () => {
        const out = fresh();
        const r = runSync(stageArgs("success", goodArtifact, out));
        equal(r.code, 0, r.stderr);
        equal(staged(out), SUCCESS_BADGE, "success badge bytes");
    });

    defineTest("a success lane with a missing artifact stages grey, annotates, and exits 3", () => {
        const out = fresh();
        const r = runSync(stageArgs("success", missingArtifact, out));
        equal(r.code, 3, "unusable evidence is exit 3");
        equal(staged(out), GREY_BADGE, "the honest grey badge is still staged");
        check(r.stdout.includes("::error::"), "the fault is annotated");
    });

    defineTest("a success lane whose artifact is a directory stages grey and exits 3", () => {
        const out = fresh();
        const dir = join(work, "artifact-is-a-dir");
        mkdirSync(dir, { recursive: true });
        const r = runSync(stageArgs("success", dir, out));
        equal(r.code, 3, "a directory is not evidence");
        equal(staged(out), GREY_BADGE, "grey badge");
    });

    for (const [name, text] of INVALID_BADGES) {
        defineTest(`a success lane with an invalid artifact (${name}) stages grey, never green`, () => {
            const out = fresh();
            const r = runSync(stageArgs("success", artifact(`invalid-${n}.json`, text), out));
            equal(r.code, 3, "exit 3");
            equal(staged(out), GREY_BADGE, "grey badge");
        });
    }

    defineTest("a success lane whose artifact records failure stages grey, not green", () => {
        const out = fresh();
        const r = runSync(stageArgs("success", failureArtifact, out));
        equal(r.code, 3, "the contradiction is a fault");
        equal(staged(out), GREY_BADGE, "grey badge");
    });

    defineTest("a failed lane cannot be turned green by a success artifact", () => {
        const out = fresh();
        const r = runSync(stageArgs("failure", goodArtifact, out));
        equal(r.code, 0, r.stderr);
        equal(staged(out), FAILURE_BADGE, "red");
    });

    defineTest("staging overwrites a previous badge, so a skipped lane never leaves green behind", () => {
        const out = fresh();
        equal(runSync(stageArgs("success", goodArtifact, out)).code, 0, "first stage");
        equal(runSync(stageArgs("skipped", missingArtifact, out)).code, 0, "second stage");
        equal(staged(out), SKIPPED_BADGE, "the second badge replaced the first");
    });

    defineTest("stage reports state and colour in $GITHUB_OUTPUT", () => {
        const out = fresh();
        const outputFile = join(work, `output-${n}.txt`);
        const r = runSync(stageArgs("failure", missingArtifact, out), { GITHUB_OUTPUT: outputFile });
        equal(r.code, 0, r.stderr);
        equal(readFileSync(outputFile, "utf8"), "state=failure\ncolour=red\n", "outputs");
    });

    for (const [name, args] of [
        ["no --out-dir", ["stage", "--label", LABEL, "--lane-result", "success", "--artifact", "x", "--path", DEST]],
        ["no --lane-result", ["stage", "--label", LABEL, "--artifact", "x", "--out-dir", "o", "--path", DEST]],
        ["no --artifact", ["stage", "--label", LABEL, "--lane-result", "success", "--out-dir", "o", "--path", DEST]],
        ["a path outside badges/", ["stage", "--label", LABEL, "--lane-result", "failure", "--artifact", "x", "--out-dir", "o", "--path", "../k9.json"]],
        ["a path with a subdirectory", ["stage", "--label", LABEL, "--lane-result", "failure", "--artifact", "x", "--out-dir", "o", "--path", "badges/a/k9.json"]],
        ["an unsafe label", ["stage", "--label", "K9\n::error::x", "--lane-result", "failure", "--artifact", "x", "--out-dir", "o", "--path", DEST]],
    ]) {
        defineTest(`stage with ${name} is a usage error and writes nothing`, () => {
            const r = runSync(args);
            equal(r.code, 2, "usage error");
            check(!existsSync("o"), "nothing is written for a usage error");
        });
    }

    defineSection("3. Every staged badge is I-JSON / JCS (scripts/check-ijson-jcs.sh --enforce)");

    defineTest("every state's staged badge is well-formed I-JSON in JCS form", () => {
        const all = join(work, "all-states");
        for (const state of ["success", "failure", "skipped", "cancelled", "unavailable", "unknown"]) {
            const lane = state === "success" ? goodArtifact : missingArtifact;
            const r = runSync(["stage", "--label", LABEL, "--lane-result", state, "--artifact", lane, "--out-dir", join(all, state), "--path", DEST]);
            equal(r.code, 0, `${state}: ${r.stderr}`);
        }
        const verdict = ijsonCheck(all);
        equal(verdict.code, 0, `check-ijson-jcs --enforce:\n${verdict.out}`);
        check(/6 file\(s\) checked, 6 canonical, 0 not canonical, 0 invalid/.test(verdict.out), `expected six canonical files:\n${verdict.out}`);
    });

    defineTest("the grey fault badge is I-JSON / JCS too", () => {
        const out = fresh();
        equal(runSync(stageArgs("success", missingArtifact, out)).code, 3, "grey");
        const verdict = ijsonCheck(out);
        equal(verdict.code, 0, `check-ijson-jcs --enforce:\n${verdict.out}`);
    });

    defineTest("the checker rejects the pre-JCS key order (the control: it can fail)", () => {
        const dir = join(work, "legacy-order");
        mkdirSync(dir, { recursive: true });
        writeFileSync(join(dir, "k9.json"), LEGACY_ORDER_SUCCESS);
        check(ijsonCheck(dir).code !== 0, "the old byte order must not pass --enforce");
    });

    defineTest("a staged badge parses as a Shields endpoint object", () => {
        const out = fresh();
        runSync(stageArgs("failure", missingArtifact, out));
        const badge = parseJson(staged(out), "staged badge");
        equal(JSON.stringify(Object.keys(badge)), '["color","label","message","schemaVersion"]', "JCS key order");
        equal(badge.schemaVersion, 1, "Shields schemaVersion");
    });
}

// ---------------------------------------------------------------------------
// The helper no longer touches git, a branch or the network
// ---------------------------------------------------------------------------

function defineNoGitCases({ work, goodArtifact }) {
    defineSection("4. No git refs, no network, no credential");

    defineTest("the retired `publish` command fails loudly and writes nothing", () => {
        const before = readdirSync(work).length;
        const r = runSync(["publish", "--label", LABEL, "--lane-result", "success", "--artifact", goodArtifact, "--branch", "governance-badges", "--path", DEST]);
        equal(r.code, 1, "publish exits 1");
        check(/publish. is retired/.test(r.stderr), `says why:\n${r.stderr}`);
        equal(readdirSync(work).length, before, "no file was created");
    });

    defineTest("the helper source contains no network, API, branch or git code", () => {
        const source = readFileSync(HELPER, "utf8");
        // Comments may name the retired design; code may not use it.
        const code = source.split("\n").filter((l) => !/^\s*(\/\/|\*|\/\*)/.test(l)).join("\n");
        for (const [what, pattern] of [
            ["fetch(", /\bfetch\s*\(/],
            ["node:http", /node:https?\b/],
            ["node:net", /node:(net|tls|dns)\b/],
            ["child_process", /child_process/],
            ["the REST API host", /api\.github\.com/],
            ["a refs/ path", /\/git\/refs|refs\/heads/],
            ["the contents API", /\/contents\//],
            ["a token", /GITHUB_TOKEN|GH_TOKEN|Authorization/],
        ]) {
            check(!pattern.test(code), `scripts/governance-badge.js code must not use ${what}`);
        }
        check(!/--branch|--api-url|--token/.test(code), "no branch/API/token options remain");
    });

    defineTest("stage and render run with no token, API URL or network (the environment has none)", () => {
        const env = baseEnv();
        check(!("GITHUB_TOKEN" in env) && !("GH_TOKEN" in env) && !("GITHUB_API_URL" in env), "test environment is bare");
        const out = join(work, "bare");
        const r = runSync(stageArgs("failure", "unused", out), { HTTPS_PROXY: "http://127.0.0.1:9", HTTP_PROXY: "http://127.0.0.1:9" });
        equal(r.code, 0, `an unreachable proxy cannot matter: ${r.stderr}`);
    });

    defineTest("stage leaves a git work tree's refs and index untouched", () => {
        const repo = join(work, "gitrepo");
        mkdirSync(repo, { recursive: true });
        const git = (...a) => spawnSync("git", ["-C", repo, ...a], { encoding: "utf8" });
        if (git("init", "-q").status !== 0) return; // no git available: the source scan above still holds
        const snapshot = () => `${git("for-each-ref").stdout}|${git("status", "--porcelain=v1", "--ignored").stdout}|${git("rev-parse", "--verify", "-q", "HEAD").stdout}`;
        const before = snapshot();
        const r = spawnSync(RUNTIME, [HELPER, ...stageArgs("failure", "unused", join(tmpdir(), "governance-badge-outside-repo-" + process.pid))], { cwd: repo, env: baseEnv(), encoding: "utf8" });
        rmSync(join(tmpdir(), "governance-badge-outside-repo-" + process.pid), { recursive: true, force: true });
        equal(r.status, 0, r.stderr);
        equal(snapshot(), before, "refs, HEAD and work tree status are unchanged");
    });
}


const CASE_DEFINERS = [defineRenderingCases, defineStageCases, defineNoGitCases];

async function main() {
    const runtimeLabel = process.versions.bun ? `bun ${process.versions.bun}` : `node ${process.versions.node}`;
    console.log(`runtime: ${runtimeLabel} (${RUNTIME})`);
    console.log(`helper:  ${HELPER}`);
    const work = mkdtempSync(join(tmpdir(), "governance-badge-test-"));
    const artifactDir = join(work, "artifacts");
    mkdirSync(artifactDir, { recursive: true });

    const artifact = (name, text) => {
        const file = join(artifactDir, name);
        writeFileSync(file, text);
        return file;
    };
    const missingArtifact = join(artifactDir, "does-not-exist.json");
    const goodArtifact = artifact("success.json", SUCCESS_BADGE);
    const failureArtifact = artifact("failure.json", FAILURE_BADGE);

    const ctx = { work, artifactDir, artifact, missingArtifact, goodArtifact, failureArtifact };

    try {
        for (const define of CASE_DEFINERS) define(ctx);
        await runSuite();
    } finally {
        rmSync(work, { recursive: true, force: true });
    }

    console.log("");
    console.log(`${passed} passed, ${failed} failed`);
    if (failed > 0) {
        for (const failure of failures) console.log(`  failed: ${failure.name}`);
        process.exit(1);
    }
}

try {
    await main();
} catch (err) {
    console.error(err?.stack ? err.stack : err);
    process.exit(1);
}
