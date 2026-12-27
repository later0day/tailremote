import test from 'node:test';
import assert from 'node:assert/strict';
import retryCapacity from '../scripts/retry-capacity.cjs';

const capacity = [{ message: 'The job was not acquired by Runner of type hosted even after multiple attempts' }];
const queuedJob = {
  name: 'build-macos', conclusion: 'cancelled', steps: [],
  check_run_url: 'https://api.github.com/repos/example/tailremote/check-runs/42',
};

async function simulate({ jobs = [queuedJob], annotations = capacity, run = {}, event = {} } = {}) {
  const eventRun = {
    id: 100, run_attempt: 1, event: 'push', head_branch: 'main',
    head_repository: { full_name: 'example/tailremote' }, ...event,
  };
  const currentRun = { ...eventRun, status: 'completed', conclusion: 'failure', ...run };
  const calls = [];
  const actions = {
    getWorkflowRun: async () => ({ data: currentRun }),
    listJobsForWorkflowRunAttempt() {},
    reRunWorkflowFailedJobs: async (args) => { calls.push(args); },
  };
  const checks = { listAnnotations() {} };
  await retryCapacity({
    github: {
      rest: { actions, checks },
      paginate: async (method) => method === actions.listJobsForWorkflowRunAttempt ? jobs : annotations,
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
});

test('does not retry test or compiler failures, even alongside capacity failures', async () => {
  const failedTest = { ...queuedJob, name: 'tests', conclusion: 'failure', steps: [{ conclusion: 'failure' }] };
  assert.deepEqual(await simulate({ jobs: [queuedJob, failedTest] }), []);
});

test('does not treat every cancellation or missing log as capacity', async () => {
  assert.deepEqual(await simulate({ annotations: [{ message: 'Cancelled by a user' }] }), []);
  assert.deepEqual(await simulate({ annotations: [] }), []);
  assert.deepEqual(await simulate({ jobs: [{ ...queuedJob, check_run_url: undefined }] }), []);
  assert.deepEqual(await simulate({ jobs: [{ ...queuedJob, steps: [{ conclusion: 'success' }] }] }), []);
});

test('stops after three attempts and ignores stale events and active runs', async () => {
  assert.deepEqual(await simulate({ run: { run_attempt: 3 }, event: { run_attempt: 3 } }), []);
  assert.deepEqual(await simulate({ run: { run_attempt: 2 } }), []);
  assert.deepEqual(await simulate({ run: { status: 'in_progress' } }), []);
  assert.deepEqual(await simulate({ run: { conclusion: 'cancelled' } }), []);
});

test('ignores pull requests, foreign repositories and other branches', async () => {
  for (const event of [{ event: 'pull_request' }, { head_branch: 'feature' },
    { head_repository: { full_name: 'someone-else/tailremote' } }]) {
    assert.deepEqual(await simulate({ event }), []);
  }
});
