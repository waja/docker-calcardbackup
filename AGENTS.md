# AGENTS.md

These instructions extend the shared development guidelines in
[waja/waja/AGENTS.md](https://github.com/waja/waja/blob/main/AGENTS.md).
The central guidelines apply to this repository. This file documents
project-specific architecture, Docker behavior, release procedures, CI,
security boundaries, and workflow exceptions.

## Repository-specific workflow

- Create every new pull request as a Draft, including when implementation, validation, and self-review are already complete. Keep it in Draft until explicit user approval to mark it ready for review; return it to Draft if further implementation work becomes necessary.
- Pull requests target `development`, the repository's integration branch.
- For ordinary PRs, wait for the automated reviews configured and expected
  for that PR before merging. Determine expected reviewers from repository
  and organization configuration and documented trigger conditions; a
  documented skip is not a missing review.
- Renovate PRs explicitly eligible under this repository's automerge
  allowlist are an intentional exception to separate automated-review waits.
  Retain this low-touch path for routine dependency updates; do not add a
  second bot-review gate unless a concrete risk justifies its maintenance
  cost. Keep the allowlist narrow and do not bypass checks required by
  repository policy.
- Major updates of allowlisted scanner actions remain eligible under the
  deliberate low-touch policy. Required checks verify that configured
  scanner steps execute successfully, but they do not guarantee unchanged
  detection coverage: Trivy and Anchore currently report findings without
  failing their jobs, while Dockle has a blocking policy. Retaining major
  scanner-action automerge accepts this residual risk for this small
  project; it does not mean green CI proves equivalent scan results.
- After the final push, ensure CI and applicable reviews apply to the current
  PR head, and resolve or consciously disposition outstanding review threads.
  Merge only after all checks required by repository policy and applicable
  workflows have succeeded. Do not require workflows whose documented trigger
  conditions were not met.
  Pass the checked head SHA as an expected SHA to the merge operation; abort
  if it no longer matches.
- Immediately before merging, re-fetch the PR head SHA, expected review
  status, and unresolved review threads. If the head changed, a new review
  arrived, or a thread was added or reopened since the previous assessment,
  stop and reassess before merging. Do not add a separate workflow or
  merge-gate mechanism solely for this check.
- If an expected review is missing, skipped, or cannot complete, establish
  why. For ordinary PRs, proceed without an optional review only after
  explicit user approval; never bypass a review or check required by
  repository or organization policy.

## CI security and SARIF handling

- Treat pull-request-controlled code as untrusted in CI. Never expose publishing credentials or privileged secrets to untrusted PR workflows; keep publishing and unrelated write permissions out of PR validation.
- Keep CodeQL pull-request analysis read-only. The separate
  `codeql-pr-upload.yml` workflow must run from the default branch, verify
  the current PR head against the completed source run, and rerun the scanner
  from trusted workflow code before publishing. This scan path depends on the
  repository Actions policy allowing `pull_request_target` for
  `.github/workflows/codeql.yml`. If GitHub blocks that event, neither the
  PR scan nor its `workflow_run` publisher starts, and PR CodeQL results
  remain unavailable until the policy allows the event.
- Use `.github/codeql/codeql-config.yml` from the trusted checkout for both
  PR scans; never let a PR-controlled configuration select queries or
  exclusions. PR source may be checked out for static analysis, but must
  remain data only: never execute PR-controlled scripts, actions, build
  steps, or configuration. Keep checkout credentials unpersisted.
- Do not consume SARIF or other artifacts produced by an untrusted PR
  workflow. Grant `security-events: write` only to trusted publishing jobs:
  CodeQL branch analysis, the separately validated CodeQL PR publisher, and
  the container SARIF uploader in `docker.image.yml`. The container uploader
  is limited to eligible trusted non-PR events by that workflow's event, ref,
  and actor conditions; it must not run for `pull_request` events or execute
  PR-controlled code. Do not grant this permission to ordinary PR validation
  or scanner jobs, or to workflows or code controlled by a pull request.
- Container scanner jobs in `docker.image.yml` must not persist raw SARIF
  reports as workflow artifacts for PR runs. SARIF artifacts are uploaded
  only for non-PR events and are short-lived; separate uploader jobs grant
  `security-events: write` only on those trusted events. Pull-request SARIF
  publication remains deferred to issue #256 and must use a trusted handoff
  without public report artifacts. Do not switch those container scans to
  `pull_request_target` or expose additional credentials to PR-controlled
  code. These restrictions apply to the container scanners; the separate
  CodeQL PR workflow uses `pull_request_target` with trusted workflow code
  and read-only scan permissions, then publishes through its separately
  validated trusted publisher.
- Any future SARIF handoff must establish provenance for the exact
  repository, ref, and commit using evidence from a trusted workflow.
  Prefer rerunning the scanner from the trusted workflow definition against
  the verified PR commit, with scanner setup, queries, exclusions, and other
  security-relevant configuration loaded only from an approved trusted
  revision. Never trust a SARIF file or metadata produced by an untrusted PR
  workflow as proof of what was scanned.
- If an artifact handoff is unavoidable, validate its integrity, SARIF
  content, and target against trusted workflow evidence before upload. Reject
  the report when provenance cannot be established. Artifact handoff can
  reduce duplicate work but adds provenance and validation complexity; it
  must not weaken the trust boundary or create public PR SARIF artifacts.

## Project: docker-calcardbackup

### Architecture and important files

- This repository builds the `waja/calcardbackup` Docker image.
- The image is based on Alpine Linux and installs upstream
  `BernieO/calcardbackup` from Codeberg.
- `Dockerfile` is the authoritative build definition. It declares the
  upstream version through `CALCARDBACKUP_VERSION`.
- `run.sh` configures the backup command, optionally waits for Nextcloud
  and the database before an initial backup, writes cron configuration,
  and starts `crond` in the foreground.
- `README.md` documents image usage and environment variables.
- `docker-compose-example.yml` and
  `docker-compose-complex-example.yml` are deployment examples.
- `.github/workflows/docker.image.yml` contains lint/security checks,
  image build and test jobs, artifact handling, and image publishing.
- `.github/actions/codeql-analysis/action.yml` contains the shared CodeQL
  initialization and analysis steps for GitHub Actions workflow files.
  `.github/workflows/codeql.yml` invokes it for trusted branch scans and
  read-only `pull_request_target` scans. The PR scan requires the repository
  Actions policy to allow `pull_request_target` for this workflow. If GitHub
  blocks the event, the PR scan and its `workflow_run` publisher do not start,
  so PR CodeQL results are unavailable until the policy is updated. The PR job
  runs from the trusted base workflow, loads the helper from the trusted base
  commit, and checks out PR source separately as static-analysis input only.
  The workflow has no manual dispatch trigger, so privileged scans run only
  on pushes and the schedule.
  `.github/workflows/codeql-pr-upload.yml` runs from the trusted default
  branch. The trusted PR scan passes only its PR number, source repository,
  and exact head SHA through a small metadata artifact (never SARIF). The
  publisher validates that metadata against the live PR, reruns CodeQL using
  trusted configuration, rechecks the PR immediately before upload, and
  publishes only if the head still matches. Metadata artifacts are retained
  for seven days and named per workflow-run attempt so delayed publishers and
  reruns can retrieve the correct metadata. The publisher deliberately does
  not cancel concurrent runs.
  This split keeps write access to Code Scanning out of the PR-triggered
  workflow and avoids trusting SARIF produced by an untrusted workflow. Its
  costs are a second CodeQL run for each PR, additional runner time and result
  latency, plus maintenance of a second workflow and its metadata handoff.
  Publication can still fail if the artifact expires, the source repository
  is unavailable, the trusted default-branch listener is not installed, or
  checkout, API verification, CodeQL, or upload fails. Scans are skipped when
  the PR head changes before the final check. A small time-of-check/time-of-use
  window remains between that check and the SARIF upload: the upload must use
  GitHub's mutable pull-request ref to associate results with the PR, so a
  concurrent head update in that interval cannot be made atomic by this
  workflow. Publisher runs are serialized by source repository ID and branch,
  preventing overlapping uploads for the same source branch. The concurrency
  queue is set to `max`, so pending publisher runs are retained (up to GitHub's
  documented limit) instead of replacing one another; active runs are never
  canceled. This can also serialize distinct PRs that reuse the same source
  branch name. The live-head check makes queued runs for superseded revisions
  skip publication. Serialization does not make the final PR-state check and
  upload atomic, so the small TOCTOU window remains an accepted residual risk.
  Push and scheduled runs publish branch results directly.
- `.github/renovate.json` configures Renovate for Docker and GitHub Actions.
  `.github/dependabot.yml` also configures Dependabot for those ecosystems.
  Their current scopes overlap. Avoid duplicate update PRs by assigning each
  ecosystem to one bot in a separate dependency-automation change.
- Workflow helper logic currently lives inline in `.github/workflows/`;
  do not refer to a helper-script directory unless one is added.

### Project-specific change rules

### Release procedure

- Before creating a release or backport tag, verify that the tagged commit
  contains the current `.github/workflows/docker.image.yml` release-publishing
  policy. GitHub Actions runs the workflow definition from the tagged commit,
  not from the current integration branch. An older workflow may still publish
  a version-tag build as `latest`.
- If a backport must be tagged from a commit that does not contain the current
  workflow, reconcile the mutable aliases manually after publication so
  `latest` and the version-scoped aliases point to the intended release.

- Keep build-time behavior in `Dockerfile` and runtime behavior in
  `run.sh`. Do not bake deployment-specific configuration into the image.
- When changing an environment variable, review its use in `run.sh`,
  document it in `README.md`, and update relevant Compose examples.
- Preserve existing semantics and defaults for `INIT_BACKUP`,
  `CRON_TIME`, `NC_HOST`, `NC_PORT`, `DB_HOST`, `DB_PORT`,
  `BACKUP_DIR`, `NC_DIR`, `CALCARD_OPTS`, and
  `MARIADB_SSL_SKIP`.
- Do not put real passwords or deployment-specific hostnames in Compose
  examples. Use obvious placeholders and state that credentials must change.
- Keep the upstream application version explicit and reproducible. When
  changing it, verify the corresponding Codeberg release/tag and update
  Renovate matching/version extraction if that automation is active.
- Keep base-image and GitHub Actions updates reproducible under the
  repository's dependency automation policy. Do not remove digest pinning
  or broaden automerge rules without an explicit, documented decision.
- Automerge is a policy decision. Keep Dockerfile patch and digest updates
  within the configured policy. For GitHub Actions, only explicitly
  allowlisted packages should be eligible. Major updates of allowlisted
  scanner actions remain eligible under the deliberate low-touch policy.
  Required checks ensure the configured scanner steps run successfully, but
  they do not prove that a new action version preserves detection coverage:
  Trivy and Anchore currently report findings without failing their jobs,
  whereas Dockle has a blocking policy. Accepting major scanner updates
  therefore carries a known residual risk that scan behavior or coverage may
  change without failing CI. This trade-off is intentional for this small
  project; do not imply that green CI guarantees equivalent scan results.
  Verify the actual Renovate rules before describing that policy as enforced.
- Preserve image provenance labels and build metadata unless a deliberate
  change requires otherwise.
- Treat publishing as a privileged operation. Inspect the actual event
  conditions in the workflow before changing them. Pull-request validation
  must never publish images or receive publishing credentials. Keep release
  credentials out of untrusted workflow execution. Document any intended
  manual or scheduled publishing behavior explicitly.

### Tests and CI

- Treat `.github/workflows/docker.image.yml` as the authoritative container
  build/test/publishing pipeline. `.github/workflows/codeql.yml` is the
  dedicated GitHub Actions CodeQL scanner. Inspect both workflows' job
  dependencies and event conditions before changing them; do not assume every
  job runs for every event.
- Scanner jobs execute on pull requests, but do not persist raw SARIF
  reports as workflow artifacts for those runs. SARIF artifacts are uploaded
  only for non-PR events and are short-lived; separate uploader jobs grant
  `security-events: write` only on those trusted events. Never expose that
  permission to a workflow definition or code controlled by a pull request.
  Pull-request SARIF publication remains deferred to issue #256 for the
  container scanners in `docker.image.yml`; that issue must provide a trusted
  handoff without public report artifacts. Do not switch those container
  scans to `pull_request_target` or expose additional credentials to
  PR-controlled code. These restrictions apply only to the container scanners;
  the separate CodeQL pull-request workflow uses `pull_request_target` with
  trusted workflow code and read-only scan permissions, then publishes through
  its separately validated trusted publisher.
- Keep CodeQL pull-request analysis read-only. The separate
  `codeql-pr-upload.yml` workflow must run from the default branch, verify the
  current PR head against the completed source run, and rerun the scanner from
  trusted workflow code before publishing. Use
  `.github/codeql/codeql-config.yml` from the trusted checkout for both PR
  scans; never let a PR-controlled configuration select queries or exclusions.
  PR source may be checked out for static analysis, but must remain data only:
  never execute PR-controlled scripts, actions, build steps, or configuration.
  Keep checkout credentials unpersisted. Do not consume SARIF or other
  artifacts produced by an untrusted PR workflow. The `upload-sarif` job in
  `docker.image.yml` is the only container-scanner job allowed
  `security-events: write`; its event, ref, and actor conditions must keep it
  limited to eligible trusted non-PR events. Never grant this permission to
  scanner jobs or PR-controlled workflows or code.
- Preserve the separation between lint/security checks, image build,
  container tests, and publishing.
- For Dockerfile or runtime changes, run the image build and relevant
  container behavior checks. Consider supported architecture/platform
  implications when changing base images or packages.
- For `run.sh` changes, validate shell syntax and affected startup,
  wait, backup, logging, or cron behavior.
- For dependency automation changes, validate actual dependency extraction
  and datasource lookup, not just JSON syntax or a matching regular
  expression. Provide a repeatable script or CI check where practical, and
  fail when lookup metadata is absent.
- Do not claim that a bot creates PRs for a dependency class unless an
  actual update PR or equivalent observed run demonstrates it.
- Keep validation scripts deterministic: pin tool versions where practical,
  state prerequisites, fail on missing evidence, and print useful context.

### Documentation

- Keep `README.md` aligned with actual image behavior, environment
  variables, supported invocation, and Compose examples.
- When changing runtime behavior, defaults, configuration, supported
  platforms, or user-facing commands, update `README.md` and relevant
  examples in the same PR.
- Do not document behavior that has not been implemented and verified.
- Keep this `AGENTS.md` synchronized when repository conventions,
  important files, CI behavior, or dependency automation policy change.
