#!/usr/bin/env node
// managed-by: engineering-harness templates/pr-body/pr-body-lint.mjs — the source is plugins/engineering-harness/templates/pr-body/pr-body-lint.mjs in webpros-sandbox/webpros-marketplace; fix and test it there, a local edit is lost on the next harness upgrade.
// pr-body-lint — a pull request must say what it changes, and CI is the thing that says so.
//
// Installed by harness-setup (Artefact 4) as .github/pr-body-lint/pr-body-lint.mjs, beside
// .github/pr-body-lint.json, which the repo owns. Every number lives in that file, never here: a
// threshold in this script would turn every plugin update into a conflict with the repo's own edit.
//
// What counts as written. HTML comments are stripped first, multi-line and unterminated ones
// included, so a template's placeholder prompts are not "filled". Then every line the PR template
// already carries is dropped — headings and checklist rows, with a ticked box read as the unticked
// one. What is left is what the author wrote. Without that second step an untouched template
// passes any length bar: the marketplace's own template is 2,000 characters before anyone types.
//
// The story key rule (EP-RWY-22-04). The Kōan review finds the hub story a PR is built from only
// through a JIRA key, so a PR whose title, body or branch names a hub story id (EP-RWY-22-04) must
// name a JIRA key (AIOPS-143) in its title or body. A key is read by its shape alone: no JIRA call,
// no credential. A story or epic id is removed before the key search, so its RWY-22 is never a key,
// and so is a token whose prefix names a hub id or a standard (FR-175, ADR-017, SHA-256, UTF-8).
// The branch is matched in any case: hub branches are lower case (feat/ep-rwy-22-04-key-check).
// A bot author passes, and so does a PR whose commits are all chore(kits) / chore(jira): a kit
// upgrade or a JIRA status pull names stories it does not implement. A repo with no hub stories
// never matches the id, so the rule has no switch.
//
// The story criteria rule (EP-RWY-22-06). The Kōan review reads a story's acceptance criteria only
// from the PR body, so a PR must hold, for each story its title or branch names, the block that
// /engineering-harness:harness-story-criteria prints: the heading `### Acceptance criteria — <id>`
// with at least one **Given** … **When** … **Then** block before the next heading. A story id met
// only in the body demands no block: a criterion may cite another story, and so may the prose
// ("follows EP-RWY-22-04"). It is a shape check, the same in a hub and in a spoke: no story file is
// read (a spoke's CI has no hub checkout), so a reworded paste passes here and the review judges
// whether each criterion is met. The block is read as text, so a one-line criterion, a list marker
// or a wrapped line passes; the line naming the hub commit is never matched (it moves with every
// hub commit). Same exemptions as the key rule.
//
// Usage:
//   pr-body-lint.mjs check  [--config F] [--format text|github]   body from $PR_BODY, author from $PR_AUTHOR,
//                                                                 title, branch and commit subjects (one per
//                                                                 line) from $PR_TITLE, $PR_HEAD_REF, $PR_COMMITS
//   pr-body-lint.mjs replay <prs.json> [--config F]               gh pr list --json number,author,body,title,headRefName,commits
//
// Exit codes: 0 pass, 1 the body fails the rule (replay: at least one PR would fail), 2 the config
// is missing or invalid, or a PR template cannot be read.
// No network, no shell, no writes except $GITHUB_STEP_SUMMARY. The body arrives through the
// environment, never interpolated into a script.

import { readFileSync, existsSync, readdirSync, appendFileSync } from "node:fs";
import { join } from "node:path";

export const CONFIG_REL = ".github/pr-body-lint.json";

// Where GitHub looks for a PR template. Every one found is read: lines from all of them count as
// template text, so a repo with several templates gets the same treatment from each.
const TEMPLATE_PATHS = [
  "pull_request_template.md",
  ".github/pull_request_template.md",
  "docs/pull_request_template.md",
];
const TEMPLATE_DIRS = ["PULL_REQUEST_TEMPLATE", ".github/PULL_REQUEST_TEMPLATE", "docs/PULL_REQUEST_TEMPLATE"];

export function stripComments(text) {
  return String(text ?? "").replace(/\r/g, "").replace(/<!--[\s\S]*?(?:-->|$)/g, "");
}

// A line as the comparison sees it: trimmed, inner whitespace collapsed, a ticked box unticked.
function normalise(line) {
  return line.trim().replace(/\s+/g, " ").replace(/^([-*+]) \[[ xX]\]/, "$1 [ ]");
}

/**
 * Every normalised non-blank line of the repo's PR templates. GitHub matches the names case-insensitively.
 * A template directory that does not exist is the normal case; any other read failure throws, so a
 * template the checker cannot open fails the run instead of dropping out of the comparison.
 */
export function templateLines(repoDir) {
  const files = [];
  const lower = (dir) => {
    try { return readdirSync(join(repoDir, dir)); } catch (e) {
      if (e.code === "ENOENT" || e.code === "ENOTDIR") return [];
      throw e;
    }
  };
  for (const rel of TEMPLATE_PATHS) {
    const slash = rel.lastIndexOf("/");
    const dir = slash < 0 ? "" : rel.slice(0, slash);
    const name = rel.slice(slash + 1);
    for (const f of lower(dir || ".")) if (f.toLowerCase() === name) files.push(join(repoDir, dir, f));
  }
  for (const rel of TEMPLATE_DIRS) {
    const slash = rel.lastIndexOf("/");
    const parent = slash < 0 ? "." : rel.slice(0, slash);
    const want = rel.slice(slash + 1).toLowerCase();
    for (const d of lower(parent)) {
      if (d.toLowerCase() !== want) continue;
      for (const f of lower(join(parent, d))) if (f.endsWith(".md")) files.push(join(repoDir, parent, d, f));
    }
  }
  const lines = new Set();
  for (const f of files) {
    for (const l of stripComments(readFileSync(f, "utf8")).split("\n")) {
      const n = normalise(l);
      if (n) lines.add(n);
    }
  }
  return lines;
}

/** Load and validate the repo's config. Throws with a message a person can act on. */
export function loadConfig(path) {
  if (!existsSync(path)) {
    throw new Error(`${path} is missing. The workflow takes every number from it; reinstall with harness-setup.`);
  }
  let c;
  try { c = JSON.parse(readFileSync(path, "utf8")); } catch (e) { throw new Error(`${path} is not valid JSON: ${e.message}`); }
  if (!Number.isInteger(c.minLength) || c.minLength < 0) {
    throw new Error(`${path}: "minLength" must be a whole number, 0 or more.`);
  }
  for (const key of ["requiredSections", "warnSections", "exempt"]) {
    if (c[key] === undefined) c[key] = [];
    if (!Array.isArray(c[key]) || c[key].some((s) => typeof s !== "string" || !s.trim())) {
      throw new Error(`${path}: "${key}" must be a list of non-empty strings.`);
    }
  }
  return c;
}

// The PR event says `dependabot[bot]`; `gh pr list` says `app/dependabot`. Same account.
const canonAuthor = (s) => String(s || "").toLowerCase().replace(/^app\/(.+)$/, "$1[bot]");
function sameAuthor(a, b) {
  return canonAuthor(a) === canonAuthor(b);
}

const STORY_ID = /\bEP-[A-Z][A-Z0-9]*-\d{2,}-\d{2,}\b/g;
// A story id and its epic's id (EP-RWY-22) both hold a key-shaped tail; neither is a key.
const HUB_ID = /\bEP-[A-Z][A-Z0-9]*-\d{2,}(?:-\d{2,})?\b/g;
const JIRA_KEY = /\b([A-Z][A-Z0-9]+)-\d+\b/g;
// Key-shaped tokens that are never a JIRA key: hub ids (requirements, decisions, boundaries) and
// standards. A fixed list, no config: a hub story PR cites these as a matter of course.
const NOT_A_KEY = new Set(["FR", "NFR", "SM", "OQ", "AD", "ADR", "BOUND", "QA", "D", "SHA", "UTF", "ISO", "RFC", "CVE", "GO", "EP"]);
const CHORE_SUBJECT = /^chore\((kits|jira)\)!?:/;

/**
 * The hub story ids a PR names in `text` or in its branch (any case), upper case, in the order
 * met. Empty when the story rules do not apply: a bot author, or commits that are all
 * chore(kits) / chore(jira). `commits` is the PR's commit subjects; an empty list exempts nothing.
 */
function storyIds(text, { branch = "", commits = [], author = "" }) {
  const fromBranch = (String(branch ?? "").match(new RegExp(STORY_ID.source, "gi")) || []).map((id) => id.toUpperCase());
  const ids = [...new Set([...(text.match(STORY_ID) || []), ...fromBranch])];
  if (!ids.length) return [];
  if (canonAuthor(author).endsWith("[bot]")) return [];
  const subjects = (commits ?? []).map((c) => String(c).trim()).filter(Boolean);
  if (subjects.length && subjects.every((c) => CHORE_SUBJECT.test(c))) return [];
  return ids;
}

const stories = (ids) => `hub stor${ids.length > 1 ? "ies" : "y"} ${ids.join(", ")}`;

/**
 * The story key rule: null, or the one problem naming the story ids (of the title, the body or
 * the branch) that lack a JIRA key.
 */
export function storyKeyProblem({ title = "", body = "", branch = "", commits = [], author = "" }) {
  const text = `${title ?? ""}\n${stripComments(body)}`;
  const ids = storyIds(text, { branch, commits, author });
  if (!ids.length) return null;
  for (const m of text.replace(HUB_ID, " ").matchAll(JIRA_KEY)) if (!NOT_A_KEY.has(m[1])) return null;
  return `This PR names ${stories(ids)} but no JIRA key. Put the story's JIRA key (its jira_key:, such as ABC-123) in the PR title or description, so the Kōan review can find the story.`;
}

export const CRITERIA_COMMAND = "/engineering-harness:harness-story-criteria";
const criteriaHeading = (id) => `### Acceptance criteria — ${id}`;
const HEADING = /^#{1,6}\s/;

// What the body holds for one story: "block" when a `### Acceptance criteria — <id>` heading has,
// before the next heading, a **Given** followed by **When** and then **Then** with no other
// **Given** between them; "heading" when the heading is there with no such block; else "none".
function criteriaState(lines, id) {
  let state = "none";
  for (let i = 0; i < lines.length; i++) {
    if (lines[i].trim() !== criteriaHeading(id)) continue;
    state = "heading";
    let end = i + 1;
    while (end < lines.length && !HEADING.test(lines[end])) end++;
    for (const piece of lines.slice(i + 1, end).join("\n").split("**Given**").slice(1)) {
      const when = piece.indexOf("**When**");
      if (when >= 0 && piece.indexOf("**Then**", when) >= 0) return "block";
    }
  }
  return state;
}

/**
 * The story criteria rule: null, or the one problem naming each story of the title or the branch
 * whose criteria block the body lacks, with the command that prints it. A story id met only in the
 * body demands nothing here. Same exemptions as the key rule.
 */
export function storyCriteriaProblem({ title = "", body = "", branch = "", commits = [], author = "" }) {
  const lines = stripComments(body).split("\n");
  const ids = storyIds(String(title ?? ""), { branch, commits, author });
  const noHeading = ids.filter((id) => criteriaState(lines, id) === "none");
  const noBlock = ids.filter((id) => criteriaState(lines, id) === "heading");
  const missing = ids.filter((id) => noHeading.includes(id) || noBlock.includes(id));
  if (!missing.length) return null;
  const headings = (list) => list.map((id) => `\`${criteriaHeading(id)}\``);
  const lacks = [];
  if (noHeading.length) lacks.push(`has no ${headings(noHeading).join(" and no ")} heading (the dash is an em dash)`);
  if (noBlock.length) lacks.push(`holds the ${headings(noBlock).join(" and ")} heading with no **Given** … **When** … **Then** block under it`);
  const one = missing.length === 1;
  return `This PR's title or branch names ${stories(missing)}, but its description ${lacks.join(", and ")}. Run ${missing.map((id) => `\`${CRITERIA_COMMAND} ${id}\``).join(" and ")} in the hub and paste ${one ? "its" : "each"} output, unchanged, into the description, so the Kōan review can check the change against the ${one ? "story's" : "stories'"} acceptance criteria.`;
}

/**
 * Judge one body. Returns { ok, exempt, written, problems[], warnings[] }, where `written` is the
 * count of characters the author wrote — what minLength is measured against.
 *
 * `requiredSections` fail the check. `warnSections` (T211) are the same test reported as a warning
 * that never fails it: the rung below required, for a section the repo has not measured at the hard
 * bar yet. Risk and How to revert start there, at 0% compliance on the hubs measured 2026-10-30.
 */
export function judge(body, { config, template = new Set(), author = "", title = "", branch = "", commits = [] }) {
  if (config.exempt.some((e) => sameAuthor(e, author))) {
    return { ok: true, exempt: true, written: 0, problems: [], warnings: [] };
  }
  const lines = stripComments(body).split("\n");
  const authored = (l) => {
    const n = normalise(l);
    return n !== "" && !template.has(n);
  };
  const written = lines.filter(authored).map((l) => l.trim()).join("\n").length;
  const problems = [];

  if (written < config.minLength) {
    problems.push(
      written === 0
        ? `The PR description is empty, or is the template left unfilled. Write at least ${config.minLength} characters on what this PR changes and why.`
        : `The PR description has ${written} characters of your own text; this repo asks for at least ${config.minLength}. Say what this PR changes and why.`,
    );
  }

  // One section test, for both lists: present as a heading, and with text the author wrote under it.
  const sectionProblem = (want) => {
    const target = want.replace(/^#+\s*/, "").trim().toLowerCase();
    let level = 0, seen = false, filled = false;
    for (const l of lines) {
      const h = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(l.trim());
      if (h) {
        if (level && h[1].length <= level) level = 0;
        if (h[2].toLowerCase() === target) { level = h[1].length; seen = true; }
        continue;
      }
      if (level && authored(l)) filled = true;
    }
    if (!seen) return `The PR description has no "${want}" section.`;
    if (!filled) return `The "${want}" section is empty. Fill it in.`;
    return null;
  };
  const warnings = [];

  const storyKey = storyKeyProblem({ title, body, branch, commits, author });
  if (storyKey) problems.push(storyKey);
  const storyCriteria = storyCriteriaProblem({ title, body, branch, commits, author });
  if (storyCriteria) problems.push(storyCriteria);

  for (const want of config.requiredSections) {
    const missing = sectionProblem(want);
    if (missing) problems.push(missing);
  }

  for (const want of config.warnSections) {
    const missing = sectionProblem(want);
    if (missing) warnings.push(missing);
  }

  return { ok: problems.length === 0, exempt: false, written, problems, warnings };
}

function arg(argv, flag, fallback) {
  const i = argv.indexOf(flag);
  return i >= 0 && argv[i + 1] ? argv[i + 1] : fallback;
}

function main(argv) {
  const [cmd] = argv;
  const repo = process.cwd();
  let config;
  try { config = loadConfig(arg(argv, "--config", join(repo, CONFIG_REL))); } catch (e) {
    console.error(`pr-body-lint: ${e.message}`);
    return 2;
  }
  let template;
  try { template = templateLines(repo); } catch (e) {
    console.error(`pr-body-lint: cannot read the PR template: ${e.message}`);
    return 2;
  }

  if (cmd === "check") {
    const github = arg(argv, "--format", "text") === "github";
    const r = judge(process.env.PR_BODY, {
      config,
      template,
      author: process.env.PR_AUTHOR,
      title: process.env.PR_TITLE,
      branch: process.env.PR_HEAD_REF,
      commits: String(process.env.PR_COMMITS ?? "").split("\n"),
    });
    if (r.exempt) {
      console.log(`pr-body-lint: PASS — ${process.env.PR_AUTHOR} is on the exempt list in ${CONFIG_REL}.`);
      return 0;
    }
    for (const w of r.warnings) {
      console.log(github ? `::warning title=pr-body-lint::${w} It is a warning: the check still passes.` : `WARN: ${w}`);
    }
    if (r.ok) {
      console.log(`pr-body-lint: PASS — ${r.written} characters written (minimum ${config.minLength}).`);
      return 0;
    }
    const fix = "Edit the PR title or description. The check re-runs on the edit; no push is needed.";
    for (const p of r.problems) console.log(github ? `::error title=pr-body-lint::${p} ${fix}` : `FAIL: ${p}`);
    if (!github) console.log(fix);
    if (process.env.GITHUB_STEP_SUMMARY) {
      appendFileSync(process.env.GITHUB_STEP_SUMMARY,
        `### pr-body-lint failed\n\n${r.problems.map((p) => `- ${p}`).join("\n")}\n\n${fix}\n`);
    }
    return 1;
  }

  if (cmd === "replay") {
    const file = argv[1];
    if (!file || !existsSync(file)) {
      console.error("usage: pr-body-lint.mjs replay <prs.json>   (gh pr list --state all --limit 100 --json number,author,body,title,headRefName,commits)");
      return 2;
    }
    const prs = JSON.parse(readFileSync(file, "utf8"));
    const failed = [];
    let warned = 0;
    for (const pr of prs) {
      const r = judge(pr.body, {
        config,
        template,
        author: pr.author?.login,
        title: pr.title,
        branch: pr.headRefName,
        commits: (pr.commits || []).map((c) => c.messageHeadline),
      });
      if (!r.ok) failed.push(`#${pr.number} (${pr.author?.login}, ${r.written} chars): ${r.problems.join(" ")}`);
      if (!r.exempt && r.warnings.length) warned++;
    }
    console.log(`pr-body-lint replay: ${failed.length} of ${prs.length} PRs would fail.`);
    if (config.warnSections.length) {
      console.log(`  ${warned} of ${prs.length} would be warned on ${config.warnSections.join(", ")} — the compliance number that decides when they move to requiredSections.`);
    }
    for (const f of failed) console.log(`  ${f}`);
    return failed.length ? 1 : 0;
  }

  console.error("usage: pr-body-lint.mjs check [--config F] [--format text|github] | replay <prs.json> [--config F]");
  return 2;
}

if (process.argv[1] && process.argv[1].endsWith("pr-body-lint.mjs")) process.exit(main(process.argv.slice(2)));
