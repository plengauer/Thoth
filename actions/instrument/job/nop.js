// The main phase of the job-level instrumentation, which usually has nothing to do.
// All the work happens before the first and after the last step of a job. Only when the action could not run that early,
// because it is checked out as part of the job, the setup is done here instead.

const process = require('process');
const fs = require('fs');
if (process.env['OTEL_SHELL_CONFIG_GITHUB_INJECT_ON_MAIN'] == 'TRUE') {
  // action is local and pre steps is not supported because the action needs to be checked out first and then its too let to execute a pre step
  require('./inject_and_init.js');
} else if (process.env['STATE_cache_restored'] && process.env['GITHUB_OUTPUT']) {
  // outputs written by the pre step are not readable by later steps, the main step is the one that can provide them
  fs.appendFileSync(process.env['GITHUB_OUTPUT'], `cache_restored=${process.env['STATE_cache_restored']}\n`);
}
