const CAPACITY_ERROR = /(?:not acquired by Runner of type hosted|due to capacity constraints)/i;

function isCapacityFailure(job, annotations) {
  return ['failure', 'cancelled'].includes(job.conclusion)
    && (job.steps ?? []).length === 0
    && annotations.some((annotation) => CAPACITY_ERROR.test(annotation.message ?? ''));
}

async function retryCapacity({ github, context, core }) {
  const repository = context.repo;
  const eventRun = context.payload.workflow_run;
  const repoName = `${repository.owner}/${repository.repo}`;
  if (eventRun?.head_repository?.full_name !== repoName
      || !['push', 'workflow_dispatch'].includes(eventRun.event)
      || eventRun.head_branch !== 'main') return;

  // Re-read before mutating: a user may already have retried or cancelled it.
  const { data: run } = await github.rest.actions.getWorkflowRun({ ...repository, run_id: eventRun.id });
  if (run.status !== 'completed' || run.conclusion !== 'failure'
      || run.run_attempt !== eventRun.run_attempt || run.run_attempt >= 3) return;

  const jobs = await github.paginate(github.rest.actions.listJobsForWorkflowRunAttempt, {
    ...repository, run_id: run.id, attempt_number: run.run_attempt, per_page: 100,
  });
  const unsuccessful = jobs.filter((job) => !['success', 'skipped'].includes(job.conclusion));
  if (!unsuccessful.length) return;

  for (const job of unsuccessful) {
    if (!job.check_run_url) return;
    const checkRunID = Number(new URL(job.check_run_url).pathname.split('/').pop());
    if (!Number.isSafeInteger(checkRunID)) return;
    const annotations = await github.paginate(github.rest.checks.listAnnotations, {
      ...repository, check_run_id: checkRunID, per_page: 100,
    });
    if (!isCapacityFailure(job, annotations)) {
      core.info(`No automatic retry: ${job.name} is not a confirmed runner capacity failure.`);
      return;
    }
  }

  await github.rest.actions.reRunWorkflowFailedJobs({ ...repository, run_id: run.id });
  core.info(`Runner capacity retry requested for run ${run.id}, attempt ${run.run_attempt + 1}/3.`);
}

module.exports = retryCapacity;
module.exports.isCapacityFailure = isCapacityFailure;
