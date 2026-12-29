// Entry point of the check suite-level instrumentation.
// GitHub starts actions with node.js, so this only launches the shell script next to it that does the actual work.
// It does nothing on anything but Linux.

const process = require('process')
const { spawn } = require('child_process');

function run(executable, args = []) {
  if (process.platform != 'linux') return;
  return new Promise((resolve, reject) => {
    const process = spawn(executable, args,  { cwd: __dirname, stdio: 'inherit' });
    process.on('close', code => code == 0 ? resolve(code) : reject(code));
    process.on('error', error => reject(new Error(error)));
  });
}

run('/bin/bash', [ '-e', __dirname + '/main.sh' ])
