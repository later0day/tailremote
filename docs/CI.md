# CI and release recovery

The macOS jobs build and test once per attempt. Attempt 1 uses `macos-15`,
attempt 2 uses `macos-26`, and attempt 3 returns to `macos-15`. Successful
Windows and Linux jobs are retained when GitHub reruns failed jobs. Release
packaging downloads the single `macos-arm64` artifact, keeping the DMG, ZIP,
and tar archive from the same build together.

`Retry runner capacity` runs on Ubuntu after a failed CI or Release workflow
on this repository's `main` branch. It requests another attempt only when all
unsuccessful jobs have no executed steps and GitHub check annotations explicitly
report a hosted runner capacity failure. It checks the current attempt to avoid
duplicating a manual retry and stops after three attempts. Test failures,
compilation errors, manual cancellations, and unknown failures need inspection.
It uses `GITHUB_TOKEN`; a personal access token or a local watchdog is unnecessary.

This policy reduces manual recovery; both hosted macOS labels can still lack
capacity. Job timeouts limit execution time, not time waiting for a runner.
After the retry limit, inspect the annotations and rerun failed jobs manually.
Do not skip checks or publish an incomplete release to work around capacity.
Dedicated runner capacity would require a separately maintained Mac or a paid
runner; neither is configured by these workflows.

The previous two-entry matrix was not a first-success race. A matrix runs every
entry, and downstream jobs normally wait for every required job to succeed.
Flattening two artifact directories could also mix packages from different
builds. The workflows now use a single job and a single artifact instead.

See GitHub's documentation on [matrix execution](https://docs.github.com/en/actions/how-tos/write-workflows/choose-what-workflows-do/run-job-variations),
[job dependencies](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax#jobsjob_idneeds),
and [workflow-run events](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#workflow_run).
