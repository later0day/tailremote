const CAPACITY_ERROR = /(?:not acquired by Runner of type hosted|due to capacity constraints)/i;

function isCapacityFailure(job, annotations) {
  return ['failure', 'cancelled'].includes(job.conclusion)
    && Array.isArray(job.steps) && job.steps.length === 0
    && annotations.some((annotation) => CAPACITY_ERROR.test(annotation.message ?? ''));
}

async function retryCapacity({ github, context, core }) {
  const repository = context.repo;
  const eventRun = context.payload.workflow_run;
  const repoName = `${repository.owner}/${repository.repo}`;
  if (eventRun?.head_repository?.full_name !== repoName
      || !['push', 'workflow_dispatch'].includes(eventRun.event)
      || eventRun.head_branch !== 'main'
      || !['CI Checks', 'Release'].includes(eventRun.name)) return;

  const isEligible = (run) => run.id === eventRun.id
    && run.name === eventRun.name && run.workflow_id === eventRun.workflow_id
    && run.head_repository?.full_name === repoName && run.event === eventRun.event
    && run.head_branch === 'main' && run.head_sha === eventRun.head_sha
    && run.run_number === eventRun.run_number
    && run.status === 'completed' && run.conclusion === 'failure'
    && Number.isSafeInteger(run.run_attempt) && run.run_attempt >= 1
    && run.run_attempt === eventRun.run_attempt && run.run_attempt < 3;

  async function isCurrentCI(run) {
    // Release dispatches may deliberately target an older commit on main.
    if (run.name !== 'CI Checks') return true;
    if (!Number.isSafeInteger(run.workflow_id) || !Number.isSafeInteger(run.run_number)
        || !/^[a-f0-9]{40}$/i.test(run.head_sha ?? '')) return false;
    const { data: branch } = await github.rest.repos.getBranch({ ...repository, branch: 'main' });
    if (branch.commit?.sha !== run.head_sha) return false;
    const runs = await github.paginate(github.rest.actions.listWorkflowRuns, {
      ...repository, workflow_id: run.workflow_id, branch: 'main', per_page: 100,
    });
    if (!Array.isArray(runs) || !runs.some((other) => other.id === run.id
        && other.run_number === run.run_number && other.run_attempt === run.run_attempt)) return false;
    return runs.every((other) => {
      if (other.head_repository?.full_name !== repoName || other.head_branch !== 'main'
          || !['push', 'workflow_dispatch'].includes(other.event)) return true;
      return other.workflow_id === run.workflow_id && Number.isSafeInteger(other.run_number)
        && other.run_number <= run.run_number;
    });
  }

  // Re-read before mutating: a user may already have retried or cancelled it.
  const { data: run } = await github.rest.actions.getWorkflowRun({ ...repository, run_id: eventRun.id });
  if (!isEligible(run) || !await isCurrentCI(run)) return;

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

  // Annotation pagination can take time. Repeat both the attempt/cancellation
  // and CI supersession checks immediately before asking GitHub to rerun.
  const { data: latest } = await github.rest.actions.getWorkflowRun({ ...repository, run_id: run.id });
  if (!isEligible(latest) || !await isCurrentCI(latest)) return;
  await github.rest.actions.reRunWorkflowFailedJobs({ ...repository, run_id: latest.id });
  core.info(`Runner capacity retry requested for run ${run.id}, attempt ${run.run_attempt + 1}/3.`);
}

module.exports = retryCapacity;
module.exports.isCapacityFailure = isCapacityFailure;
