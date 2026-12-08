#!/usr/bin/env bun
// SPDX-License-Identifier: MPL-2.0
// Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
//
// governance-badge.js - render and stage the estate's per-lane Shields
// endpoint badges.
//
// WHAT THIS OWNS
//
// Every RSR repo serves one small JSON file per validation lane from its
// GitHub Pages site:
//
//     https://<owner>.github.io/<repo>/badges/k9.json
//
// The `badges` job of .github/workflows/dogfood-gate.yml STAGES the file into a
// directory and uploads it as the `governance-badge-site` workflow artifact;
// .github/workflows/pages.yml deploys that artifact to Pages. Nothing here
// writes a git ref: no branch, no commit, no refs/contents API call, no
// network at all. (Owner ruling 2026-12-08: the Branch-Floor rulesets refuse
// creating or updating the old `governance-badges` branch with GITHUB_TOKEN,
// HTTP 422, so the badge is published as an artifact and deployed to Pages.)
// The retired `publish` command now fails loudly instead of doing anything.
//
// This script is the only thing in the template that renders the badges: the
// state mapping used to live in inline `jq` in the workflow (and mapped
// `skipped` to RED).
//
// THE INVARIANTS
//
//   1. Never a false green. Only a lane result of `success` may render
//      brightgreen, and only when that lane's artifact is present, valid and
//      byte-identical to what this script renders for `success`.
//   2. Well-formed output. Every badge is I-JSON (RFC 7493) serialised by JCS
//      (RFC 8785): keys in code-point order (color, label, message,
//      schemaVersion), no insignificant whitespace, one trailing newline. That
//      is what scripts/check-ijson-jcs.sh --enforce accepts, and it is also a
//      valid Shields endpoint object.
//   3. Fail closed, and say which failure it was. Unusable lane evidence stages
//      an honest grey badge and exits 3, so the run is red and the deployed
//      badge stops claiming success.
//
// STATE MAPPING (total; every value lands in the table)
//
//   lane result      badge message   badge colour
//   ---------------  --------------  ------------
//   success          success         brightgreen
//   failure          failure         red
//   skipped          skipped         lightgrey
//   cancelled        cancelled       lightgrey
//   unavailable      unavailable     lightgrey   (lane evidence unusable)
//   anything else    unknown         lightgrey   (e.g. timed_out, neutral)
//
// A lightgrey badge means "this run did not produce a trustworthy
// success/failure result". It is deliberately NOT "green with stale data".
//
// USAGE
//
//   governance-badge.js render --label K9 --state success [--out FILE]
//   governance-badge.js stage  --label K9
//                              --lane-result <needs.<job>.result>
//                              --artifact <path to the lane's badge.json>
//                              --out-dir DIR
//                              --path badges/k9.json
//
// EXIT CODES
//
//   0  rendered or staged
//   1  failed (also: the retired `publish` command)
//   2  usage or configuration error
//   3  a GREY badge was staged because the lane's evidence was missing or
//      malformed - the badge is honest, but the run must be looked at
//
// Runtime: Bun (estate first choice) or Node >= 18. Plain CommonJS and only
// node: builtins, so both run it unchanged; no dependencies, no third-party
// action is needed to use it.

"use strict";

import { existsSync, mkdirSync, readFileSync, statSync, writeFileSync, appendFileSync } from "node:fs";
import { dirname, join } from "node:path";

// ---------------------------------------------------------------------------
// Exit codes
// ---------------------------------------------------------------------------

const EXIT_OK = 0;
const EXIT_REFUSED = 1;
const EXIT_USAGE = 2;
const EXIT_GREY_FAULT = 3;

// ---------------------------------------------------------------------------
// The single state -> badge table
// ---------------------------------------------------------------------------

const STATE_TABLE = Object.freeze({
    success: { message: "success", color: "brightgreen" },
    failure: { message: "failure", color: "red" },
    skipped: { message: "skipped", color: "lightgrey" },
    cancelled: { message: "cancelled", color: "lightgrey" },
    unavailable: { message: "unavailable", color: "lightgrey" },
    unknown: { message: "unknown", color: "lightgrey" },
});

const MESSAGES = new Set(Object.values(STATE_TABLE).map((s) => s.message));

// oneLine - anything that reaches a log line is flattened first. The step log
// is evidence, and a value that comes from an argument, an artifact path or an
// API response must not be able to forge a line in it or to terminate a
// `::error::` workflow command early.
function oneLine(value) {
    return String(value).replace(/[\u0000-\u001f\u007f]/g, " ");
}

// normaliseState - anything not in the table becomes `unknown`, never success.
function normaliseState(raw) {
    const key = String(raw === undefined || raw === null ? "" : raw).trim().toLowerCase();
    return Object.hasOwn(STATE_TABLE, key) ? key : "unknown";
}

// renderBadge - the canonical bytes: JCS (RFC 8785) key order, no whitespace,
// one trailing newline. Key order and spacing are fixed here and nowhere else,
// so "is this the badge this script renders?" is a byte comparison.
function renderBadge(label, state) {
    const entry = STATE_TABLE[normaliseState(state)];
    return (
        `{"color":${JSON.stringify(entry.color)},"label":${JSON.stringify(label)},` +
        `"message":${JSON.stringify(entry.message)},"schemaVersion":1}\n`
    );
}

// inspectBadge - is this text a shield-endpoint object this script could have
// rendered? message must be one of STATE_TABLE's, with exactly the colour this
// table pairs it with: anything else has been tampered with or came from a
// different renderer. Returns { ok, badge, errors }; never throws on bad input.
function inspectBadge(text, label) {
    const errors = [];
    let badge;
    try {
        badge = JSON.parse(text);
    } catch (err) {
        return { ok: false, badge: null, errors: [`not valid JSON (${err.message})`] };
    }
    if (badge === null || typeof badge !== "object" || Array.isArray(badge)) {
        return { ok: false, badge: null, errors: ["not a JSON object"] };
    }
    if (badge.schemaVersion !== 1) {
        errors.push(`schemaVersion is ${JSON.stringify(badge.schemaVersion)}, expected 1`);
    }
    if (label !== undefined && badge.label !== label) {
        errors.push(`label is ${JSON.stringify(badge.label)}, expected ${JSON.stringify(label)}`);
    }
    if (typeof badge.message !== "string" || badge.message.length === 0) {
        errors.push("message is missing or not a non-empty string");
    } else if (typeof badge.color !== "string" || badge.color.length === 0) {
        errors.push("color is missing or not a non-empty string");
    } else if (!MESSAGES.has(badge.message)) {
        errors.push(
            `message ${JSON.stringify(badge.message)} is not one of ${[...MESSAGES].join(", ")}`,
        );
    } else if (badge.color !== STATE_TABLE[badge.message].color) {
        errors.push(
            `message ${JSON.stringify(badge.message)} pairs with colour ` +
                `${JSON.stringify(STATE_TABLE[badge.message].color)}, not ${JSON.stringify(badge.color)}`,
        );
    }
    return { ok: errors.length === 0, badge, errors };
}

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

class UsageError extends Error {}

class RefusedError extends Error {}

// ---------------------------------------------------------------------------
// Arguments
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------

/**
 * Parse --key=value and --key value options, plus a bare --help flag.
 * Return an option map with the last duplicate winning; names are not validated.
 * @throws {UsageError} For positional arguments or options missing a value.
 */
function parseArgs(argv) {
    const opts = {};
    for (let i = 0; i < argv.length; i += 1) {
        const arg = argv[i];
        if (!arg.startsWith("--")) throw new UsageError(`unexpected argument: ${arg}`);
        const eq = arg.indexOf("=");
        if (eq !== -1) {
            opts[arg.slice(2, eq)] = arg.slice(eq + 1);
            continue;
        }
        const key = arg.slice(2);
        if (key === "help") {
            opts.help = true;
            continue;
        }
        const value = argv[i + 1];
        if (value === undefined || value.startsWith("--")) {
            throw new UsageError(`--${key} needs a value`);
        }
        opts[key] = value;
        i += 1;
    }
    return opts;
}

/**
 * Return a trimmed label of 1-32 ASCII letters, digits, spaces, dots, underscores,
 * or hyphens, starting with a letter or digit.
 * @throws {UsageError} If the label does not match these restrictions.
 */
function requireLabel(raw) {
    const label = String(raw || "").trim();
    if (!/^[A-Za-z0-9][A-Za-z0-9 ._-]{0,31}$/.test(label)) {
        throw new UsageError(`--label must be 1-32 safe characters, got ${JSON.stringify(raw)}`);
    }
    return label;
}

/**
 * Return a trimmed badges/<name>.json path, where name has 1-80 ASCII letters,
 * digits, dots, underscores, or hyphens and contains no directory separators.
 * @throws {UsageError} If the destination does not match this shape.
 */
function requireDest(raw) {
    const dest = String(raw || "").trim();
    if (!/^badges\/[A-Za-z0-9._-]{1,80}\.json$/.test(dest)) {
        throw new UsageError(
            `--path must look like badges/<lane>.json (no traversal, no other directory), got ${JSON.stringify(raw)}`,
        );
    }
    return dest;
}

// ---------------------------------------------------------------------------
// render
// ---------------------------------------------------------------------------

/**
 * Write the canonical badge to opts.out (overwriting it) or stdout and return 0.
 * Unknown states become unknown/lightgrey; output directories are not created.
 * @throws {UsageError} For an invalid label or missing state.
 * @throws {Error} Propagates filesystem errors when writing opts.out.
 */
function cmdRender(opts) {
    const label = requireLabel(opts.label);
    if (opts.state === undefined) throw new UsageError("render needs --state");
    const state = normaliseState(opts.state);
    const text = renderBadge(label, state);
    if (opts.out) {
        writeFileSync(opts.out, text);
        console.log(`governance-badge: rendered ${oneLine(opts.out)} state=${state}`);
    } else {
        process.stdout.write(text);
    }
    return EXIT_OK;
}

// ---------------------------------------------------------------------------
// Intent: what badge SHOULD this run publish?
// ---------------------------------------------------------------------------

/**
 * Resolve the lane result to { state, bytes, faults }, with canonical UTF-8
 * badge bytes. Only success reads artifact, a local file that must contain the
 * canonical success badge for label; an artifact cannot turn a failed lane green.
 * Missing/non-file, invalid, noncanonical, or contradictory evidence returns
 * unavailable with a fault. Other lane states return no faults.
 * @throws {Error} Propagates filesystem inspection and read errors.
 */
function resolveIntent({ label, laneResult, artifact }) {
    const laneState = normaliseState(laneResult);
    const faults = [];

    if (laneState !== "success") {
        const state = laneState;
        return { state, bytes: Buffer.from(renderBadge(label, state), "utf8"), faults };
    }

    const grey = (reason) => {
        faults.push(reason);
        return {
            state: "unavailable",
            bytes: Buffer.from(renderBadge(label, "unavailable"), "utf8"),
            faults,
        };
    };

    if (!existsSync(artifact) || !statSync(artifact).isFile()) {
        return grey(`the lane artifact ${artifact} is missing, so a "success" lane cannot be trusted`);
    }

    // A file that exists, is regular, and still cannot be read (EACCES, a
    // TOCTOU deletion between the stat above and here, an I/O error) is not a
    // crash: it is evidence that cannot be checked, so the badge goes grey and
    // the errno is named. Throwing here would exit 1 with a stack trace and no
    // badge, which reads as "the publisher is broken" rather than "the lane
    // evidence is unreadable" - and grey is the honest state either way.
    let text;
    try {
        text = readFileSync(artifact, "utf8");
    } catch (err) {
        return grey(
            `the lane artifact ${artifact} could not be read (${err?.code ? err.code : String(err)}),` +
                ` so a "success" lane cannot be trusted`,
        );
    }
    const verdict = inspectBadge(text, label);
    if (!verdict.ok) {
        return grey(`the lane artifact ${artifact} is not a valid shield badge: ${verdict.errors.join("; ")}`);
    }
    if (text !== renderBadge(label, verdict.badge.message)) {
        return grey(`the lane artifact ${artifact} is not byte-identical to the canonical render`);
    }
    if (verdict.badge.message !== "success") {
        return grey(
            `the lane job reports "success" but its artifact records ` +
                `${JSON.stringify(verdict.badge.message)} - refusing to stage a green badge`,
        );
    }
    return { state: "success", bytes: Buffer.from(renderBadge(label, "success"), "utf8"), faults };
}

// ---------------------------------------------------------------------------
// stage: write the badge into a directory that a Pages artifact is built from
// ---------------------------------------------------------------------------

/**
 * Resolve the lane badge (resolveIntent applies the
 * "no false green" rules) and write it to <out-dir>/<path>. Nothing here
 * talks to the network or to a branch: the Branch-Floor ruleset governs branch
 * writes, and a Pages deployment is not one. Overwrites the destination.
 * Return 0, or 3 (after writing the honest grey badge) when evidence is unusable.
 * @throws {UsageError} For missing/invalid options.
 */
function cmdStage(opts) {
    const label = requireLabel(opts.label);
    const dest = requireDest(opts.path);
    if (opts["lane-result"] === undefined) throw new UsageError("stage needs --lane-result");
    if (!opts.artifact) throw new UsageError("stage needs --artifact");
    if (!opts["out-dir"]) throw new UsageError("stage needs --out-dir");
    const intent = resolveIntent({ label, laneResult: opts["lane-result"], artifact: opts.artifact });
    const target = join(opts["out-dir"], dest);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, intent.bytes);
    const entry = STATE_TABLE[intent.state];
    console.log(
        `governance-badge: staged ${oneLine(target)} (state=${intent.state}, message=${entry.message}, colour=${entry.color})`,
    );
    for (const fault of intent.faults) console.log(`::error::${oneLine(fault)}`);
    setOutput("state", intent.state);
    setOutput("colour", entry.color);
    return intent.faults.length ? EXIT_GREY_FAULT : EXIT_OK;
}

/**
 * Append a key=value line to GITHUB_OUTPUT when set. Catch append errors
 * without failing staging; an unset target is a no-op.
 */
function setOutput(key, value) {
    const target = process.env.GITHUB_OUTPUT;
    if (!target) return;
    try {
        appendFileSync(target, `${key}=${value}\n`);
    } catch (err) {
        console.log(`governance-badge: could not write $GITHUB_OUTPUT: ${err.message}`);
    }
}

// ---------------------------------------------------------------------------
// Entry point
// ---------------------------------------------------------------------------

/** Print command usage, supported states, and exit codes to stdout. */
function usage() {
    console.log(
        [
            "usage:",
            "  governance-badge.js render --label K9 --state success [--out FILE]",
            "  governance-badge.js stage --label K9 --lane-result success --artifact FILE \\",
            "        --out-dir DIR --path badges/k9.json   (the Pages route; no branch write)",
            "",
            "States: success | failure | skipped | cancelled | unavailable | unknown.",
            "Exit: 0 ok, 1 failed, 2 usage, 3 grey staged (lane evidence unusable).",
        ].join("\n"),
    );
}

/**
 * Dispatch command-line arguments (excluding the runtime and script paths),
 * returning 0 for help or the selected command's exit code.
 * @throws {UsageError} For malformed options or an unknown command.
 * @throws {RefusedError} For the retired `publish` command.
 */
async function main(argv) {
    const command = argv[0];
    const opts = parseArgs(argv.slice(1));
    if (!command || command === "help" || opts.help || command === "--help" || command === "-h") {
        usage();
        return EXIT_OK;
    }
    if (command === "render") return cmdRender(opts);
    if (command === "stage") return cmdStage(opts);
    if (command === "publish") {
        throw new RefusedError(
            "`publish` is retired: badges are no longer written to a git branch (the Branch-Floor " +
                "rulesets refuse it). Use `stage`, upload the directory as the governance-badge-site " +
                "artifact and let pages.yml deploy it",
        );
    }
    throw new UsageError(`unknown command: ${command}`);
}

// exitCodeFor - report a failure the way the CLI always has: the message on
// stderr, and the exit code that says what kind of failure it was.
function exitCodeFor(err) {
    if (err instanceof UsageError) {
        console.error(`governance-badge: ${oneLine(err.message)}`);
        usage();
        return EXIT_USAGE;
    }
    if (err instanceof RefusedError) {
        console.error(`governance-badge: refused: ${oneLine(err.message)}`);
        return EXIT_REFUSED;
    }
    console.error(`governance-badge: ${oneLine(err?.stack || err)}`);
    return EXIT_REFUSED;
}

// process.exit() can truncate pending writes when stdout is a pipe (which is
// how Actions captures a step's log). Set the code and let the process drain
// and exit instead.
try {
    process.exitCode = await main(process.argv.slice(2));
} catch (err) {
    process.exitCode = exitCodeFor(err);
}
