import test from 'node:test';
import assert from 'node:assert/strict';
import retryCapacity from '../scripts/retry-capacity.cjs';

const capacity = [{ message: 'The job was not acquired by Runner of type hosted even after multiple attempts' }];
const queuedJob = {
  name: 'build-macos', conclusion: 'cancelled', steps: [],
  check_run_url: 'https://api.github.com/repos/example/tailremote/check-runs/42',
};

async function simulate({ jobs = [queuedJob], annotations = capacity, run = {}, event = {},
  runReads = [], mainHeads = [], workflowRuns = [], calls = [] } = {}) {
  const eventRun = {
    id: 100, run_attempt: 1, event: 'push', head_branch: 'main',
    name: 'CI Checks', workflow_id: 12, run_number: 20, head_sha: 'a'.repeat(40),
    head_repository: { full_name: 'example/tailremote' }, ...event,
  };
  const currentRun = { ...eventRun, status: 'completed', conclusion: 'failure', ...run };
  let runRead = 0;
  let branchRead = 0;
  let workflowRead = 0;
  const read = (value) => {
    if (value instanceof Error) throw value;
    return value;
  };
  const actions = {
    getWorkflowRun: async () => ({ data: { ...currentRun, ...read(runReads[runRead++] ?? {}) } }),
    listJobsForWorkflowRunAttempt() {},
    listWorkflowRuns() {},
    reRunWorkflowFailedJobs: async (args) => { calls.push(args); },
  };
  const checks = { listAnnotations() {} };
  await retryCapacity({
    github: {
      rest: { actions, checks, repos: {
        getBranch: async () => ({ data: { commit: { sha: read(mainHeads[branchRead++] ?? currentRun.head_sha) } } }),
      } },
      paginate: async (method, args) => {
        if (method === actions.listJobsForWorkflowRunAttempt) return jobs;
        if (method === actions.listWorkflowRuns) {
          assert.equal(args.workflow_id, currentRun.workflow_id);
          assert.equal(args.branch, 'main');
          return read(workflowRuns[workflowRead++] ?? [currentRun]);
        }
        assert.equal(method, checks.listAnnotations);
        return annotations;
      },
    },
    context: { repo: { owner: 'example', repo: 'tailremote' }, payload: { workflow_run: eventRun } },
    core: { info() {} },
  });
  return calls;
}

test('retries only failed jobs for a confirmed capacity cancellation', async () => {
  assert.deepEqual(await simulate({ jobs: [queuedJob, { name: 'Linux', conclusion: 'success' },
    { name: 'publish', conclusion: 'skipped' }] }), [{ owner: 'example', repo: 'tailremote', run_id: 100 }]);
});

test('accepts capacity reported as failure with no executed steps', async () => {
  assert.equal((await simulate({ jobs: [{ ...queuedJob, conclusion: 'failure' }] })).length, 1);
  assert.equal((await simulate({ annotations: [{ message: 'Unable to run due to capacity constraints' }] })).length, 1);
});

test('does not retry test or compiler failures, even alongside capacity failures', async () => {
  const failedTest = { ...queuedJob, name: 'tests', conclusion: 'failure', steps: [{ conclusion: 'failure' }] };
  assert.deepEqual(await simulate({ jobs: [queuedJob, failedTest] }), []);
});

test('does not treat every cancellation or missing log as capacity', async () => {
  assert.deepEqual(await simulate({ annotations: [{ message: 'Cancelled by a user' }] }), []);
  assert.deepEqual(await simulate({ annotations: [] }), []);
  assert.deepEqual(await simulate({ jobs: [{ ...queuedJob, check_run_url: undefined }] }), []);
  assert.deepEqual(await simulate({ jobs: [{ ...queuedJob, steps: undefined }] }), []);
  assert.deepEqual(await simulate({ jobs: [{ ...queuedJob, steps: [{ conclusion: 'success' }] }] }), []);
});

test('stops after three attempts and ignores stale events and active runs', async () => {
  assert.deepEqual(await simulate({ run: { run_attempt: 3 }, event: { run_attempt: 3 } }), []);
  assert.deepEqual(await simulate({ run: { run_attempt: 2 } }), []);
  assert.deepEqual(await simulate({ run: { status: 'in_progress' } }), []);
  assert.deepEqual(await simulate({ run: { conclusion: 'cancelled' } }), []);
  assert.equal((await simulate({ run: { run_attempt: 2 }, event: { run_attempt: 2 } })).length, 1);
});

test('CI refuses an obsolete main SHA before inspecting capacity', async () => {
  assert.deepEqual(await simulate({ mainHeads: ['b'.repeat(40)] }), []);
});

test('CI rechecks main immediately before requesting a retry', async () => {
  assert.deepEqual(await simulate({ mainHeads: ['a'.repeat(40), 'b'.repeat(40)] }), []);
});

test('CI refuses a newer push or dispatch run, including one for the same SHA', async () => {
  for (const event of ['push', 'workflow_dispatch']) {
    const newer = { id: 101, workflow_id: 12, run_number: 21, event, head_branch: 'main',
      head_repository: { full_name: 'example/tailremote' }, head_sha: 'a'.repeat(40) };
    for (const workflowRuns of [[[newer]], [undefined, [newer]]]) {
      assert.deepEqual(await simulate({ workflowRuns }), []);
    }
  }
});

test('CI ignores unrelated newer PRs, branches and repositories', async () => {
  for (const change of [{ event: 'pull_request' }, { head_branch: 'feature' },
    { head_repository: { full_name: 'someone-else/tailremote' } }]) {
    const unrelated = { id: 101, workflow_id: 12, run_number: 21, event: 'push', head_branch: 'main',
      head_repository: { full_name: 'example/tailremote' }, ...change };
    const current = { id: 100, run_number: 20, run_attempt: 1 };
    assert.equal((await simulate({ workflowRuns: [[current, unrelated], [current, unrelated]] })).length, 1);
  }
});

test('final run read catches manual cancellation, retry and changed identity races', async () => {
  for (const changed of [{ conclusion: 'cancelled' }, { status: 'in_progress' },
    { run_attempt: 2 }, { head_sha: 'b'.repeat(40) }, { workflow_id: 13 }, { run_number: 21 }]) {
    assert.deepEqual(await simulate({ runReads: [{}, changed] }), []);
  }
});

test('unknown CI freshness or failed reads cannot request a retry', async () => {
  assert.deepEqual(await simulate({ run: { workflow_id: undefined } }), []);
  assert.deepEqual(await simulate({ run: { run_number: undefined } }), []);
  assert.deepEqual(await simulate({ mainHeads: [''] }), []);
  assert.deepEqual(await simulate({ workflowRuns: [[]] }), []);
  assert.deepEqual(await simulate({ workflowRuns: [undefined, [{ id: 100, run_number: 20, run_attempt: 2 }]] }), []);
  assert.deepEqual(await simulate({ workflowRuns: [[{ event: 'push', head_branch: 'main',
    head_repository: { full_name: 'example/tailremote' } }]] }), []);
  for (const inputs of [{ mainHeads: [new Error('branch read failed')] },
    { workflowRuns: [new Error('runs read failed')] },
    { runReads: [{}, new Error('final run read failed')] }]) {
    const calls = [];
    await assert.rejects(simulate({ ...inputs, calls }));
    assert.deepEqual(calls, []);
  }
});

test('Release dispatch may intentionally build an older main SHA', async () => {
  assert.equal((await simulate({ event: { name: 'Release', event: 'workflow_dispatch' },
    mainHeads: [new Error('Release must not require latest main')],
    workflowRuns: [new Error('Release must not require latest CI run')] })).length, 1);
  assert.deepEqual(await simulate({ event: { name: 'Release', event: 'workflow_dispatch' },
    runReads: [{}, { conclusion: 'cancelled' }] }), []);
});

test('only the two named workflows can request automatic retries', async () => {
  assert.deepEqual(await simulate({ event: { name: 'Other workflow' } }), []);
});

test('ignores pull requests, foreign repositories and other branches', async () => {
  for (const event of [{ event: 'pull_request' }, { head_branch: 'feature' },
    { head_repository: { full_name: 'someone-else/tailremote' } }]) {
    assert.deepEqual(await simulate({ event }), []);
  }
});
