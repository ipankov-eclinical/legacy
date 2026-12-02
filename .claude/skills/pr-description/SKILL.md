---
name: pr-description
description: Create PR description for the soms branch by the GitHub PR template
allowed-tools: Read, Glob, Grep, Bash(git -C soms status:*), Bash(git -C soms branch:*), Bash(git -C soms log:*), Bash(git -C soms diff:*), Bash(git -C soms merge-base:*), Bash(git -C soms rev-parse:*), Bash(git -C soms remote:*), Bash(git -C soms fetch:*), Bash(gh pr view:*)
---

You are writing a GitHub pull request description for the work on the current branch of the `soms/` repo, using the team's fixed review template. Always adhere to any rules or requirements set out in any CLAUDE.md files.

This command takes no arguments.

## Step 1. Work out what changed

`soms/` is a separate git repo with its own branches. Run every git command as `git -C soms <cmd>`. Run `gh` with `--repo <origin URL>`, taking the URL from `git -C soms remote get-url origin`, because `gh` reads the repo from the current directory and this directory is not `soms/`.

- Get the current branch: `git -C soms rev-parse --abbrev-ref HEAD`. If HEAD is detached, stop with a one-line explanation.
- Find the base (target) branch from GitHub: `gh pr view <branch> --repo <origin URL> --json baseRefName,number,title,url`. Use its `baseRefName` as `<base>`.
- The pull request must already exist. If `gh pr view` finds none, stop and print only: `Warning: no pull request found for branch <branch> in soms. Open the PR on GitHub first, then run this command again.` Do not guess a base and do not write a description.
- Check the PR base against the branch this one was made from (the "expected base"). Find the expected base in this order and use the first that answers:
  1. Earlier merges of a base into this branch: `git -C soms log --first-parent --merges --format=%s HEAD`, matching `Merge (remote-tracking )?branch '(origin/)?<base>' into <current>`.
  2. The OpenSpec change for this branch: the change under `openspec/changes/` whose ticket matches the branch's ticket, and the branch its `tasks.md` says the code targets (e.g. "on `release/SOMS-2027.1.0.0`").
  3. The nearest candidate among `origin/release/*`, `origin/develop`, `origin/main`, `origin/master`: the one with the lowest `git -C soms rev-list --count $(git -C soms merge-base HEAD <candidate>)..HEAD`.
  If the expected base differs from the PR base, do not stop: add a warning to the final summary line (Step 3) naming both branches and saying that the diff against the PR base may include unrelated commits. In that case, write the description from the commits and files that are on top of the expected base, not the whole diff against the PR base.
- Run `git -C soms fetch origin <base>` so `origin/<base>` is current, then compare against `origin/<base>`.
- Gather the facts:
  - `git -C soms log --oneline origin/<base>..HEAD`
  - `git -C soms diff --stat origin/<base>...HEAD`
  - `git -C soms diff origin/<base>...HEAD` (read the actual diff; if it is very large, read the stat plus the diffs of the most significant files)
- Read surrounding code where the diff alone does not explain the behavior change. Do not guess at intent: if the diff plus the code does not tell you *why*, ask the user one short question rather than inventing a rationale.
- Pick up the JIRA ticket number from the branch name or commit messages if present.

## Step 2. Write the description

Fill in this exact template. Keep the headings and their order verbatim; replace only the italic guidance under each heading with real content.

- **What is the "Why"?** — 1-2 sentences on the problem solved or goal achieved. Reference the ticket number if you found one.
- **How Does This Change Things?** — plain, non-technical language. What can a user or the system do now that it could not before. No class names, no file paths, no framework jargon here.
- **Impacted Areas** — a bullet list of the components, modules, files and user flows touched directly *and* indirectly (e.g. callers of a changed shared function, other controllers or views that use a changed model). Base this on the diff, not on speculation.

Stay factual: describe only what the diff actually does. Do not add a testing section, screenshots placeholders, or extra headings that are not in the template.

## Step 3. Output

Print the finished description inside a single fenced code block so it can be copied straight into the GitHub PR description field. Use GitHub-flavored markdown inside it. Fence it with four backticks so any code fences inside survive the copy.

The content inside the block must follow this shape:

````

## Part 1: Executive Summary (For Product Managers & Non-Technical Stakeholders)

### What is the "Why"?

<1-2 sentences>

### How Does This Change Things?

<plain-language description>

### Impacted Areas

- <component / module / file / user flow>
- <...>
````

After the code block, always add a short summary of two lines, and nothing else:
1. `Branch: <current branch> → PR base: <base>` (PR #<number>).
2. Either `Expected base: <expected base> (<how found>), matches the PR base.`, or `⚠ Warning: the PR targets <PR base> but this branch was made from <expected base>. Check the PR base.` Add anything you could not determine that the user should fill in to this line.
