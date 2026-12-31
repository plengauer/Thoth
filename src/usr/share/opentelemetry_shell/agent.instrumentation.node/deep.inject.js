// Preloaded into node.js applications to instrument the subprocesses they start.
// It replaces the functions that create child processes, so that commands run in an instrumented shell
// and receive the currently active trace context. It also loads the GitHub and Renovate specific extensions.

const process = require('process');
const child_process = require('child_process');
const _spawn = child_process.spawn;
const _spawnSync = child_process.spawnSync;
const _exec = child_process.exec;
const _execSync = child_process.execSync;
const _execFile = child_process.execFile;
const _execFileSync = child_process.execFileSync;

delete process.env.OTEL_SHELL_COMMANDLINE_OVERRIDE;
delete process.env.OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE;
delete process.env.OTEL_SHELL_AUTO_INJECTED;

if (process.platform != 'linux') return;

require('./deep.github.js');
try { require('./deep.renovate.js'); } catch (err) { /* never break the application because of propagation */ }

child_process.spawn = function(command, args, options) {
  return otel_spawn(command, args, options, _spawn);
}

child_process.spawnSync = function(command, args, options) {
  return otel_spawn(command, args, options, _spawnSync);
}

function otel_spawn(command, args, options, original) {
  if (args && !options && !Array.isArray(args)) {
    options = args;
    args = [];
  }
  if (options && options.stdio && Array.isArray(options.stdio) && options.stdio.length > 3) return original(command, args, options);
  options = options ? options : {};
  options.env = options.env ? options.env : { ... process.env };
  const clean_command = command;
  if (command.includes('/')) command = '_otel_inject ' + command;
  shell_propagator_inject(options.env);
  options.env['OTEL_SHELL_AUTO_INSTRUMENTATION_HINT'] = command;
  if (options.shell) {
    if (typeof options.shell == 'boolean') options.shell = '/bin/sh';
    options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE'] = options.shell + ' -c ' + clean_command + ' ' + args.join(' ');
    options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE'] = process.pid;
    options.env['OTEL_SHELL_AUTO_INJECTED'] = 'FALSE'
    return original(options.shell, [ '-c', '. otel.sh\n' + command + ' "$@"', options.shell ].concat(args ? args : []), { ... options, shell: false });
  } else {
    options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE'] = [ clean_command ].concat(args ? args : []).join(' ');
    options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE'] = process.pid;
    options.env['OTEL_SHELL_AUTO_INJECTED'] = 'TRUE';
    return original('/bin/sh', [ '-c', '. otel.sh\n' + command + ' "$@"', 'node' ].concat(args ? args : []), options);
  }
}

child_process.exec = function(command, options, callback) {
  return otel_exec(command, options, callback, _exec);
}

child_process.execSync = function(command, options) {
  return otel_exec(command, options, undefined, _execSync);
}

function otel_exec(command, options, callback, original) {
  if (options && !callback && typeof options == 'function') {
    callback = options;
    options = {};
  }
  if (options && options.stdio && Array.isArray(options.stdio) && options.stdio.length > 3) return original(command, options, callback);
  const clean_command = command;
  if (command.includes('/')) command = '_otel_inject ' + command;
  options = options ? options : {};
  options.env = options.env ? options.env : { ... process.env };
  shell_propagator_inject(options.env);
  options.env['OTEL_SHELL_AUTO_INSTRUMENTATION_HINT'] = command;
  options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE'] = (options.shell ? options.shell : '/bin/sh') + ' -c ' + clean_command;
  options.env['OTEL_SHELL_COMMANDLINE_OVERRIDE_SIGNATURE'] = process.pid;
  options.env['OTEL_SHELL_AUTO_INJECTED'] = 'FALSE'
  return original('. otel.sh\n' + command, options, callback);
}

/*
child_process.execFile = function(file, args, options, callback) {
  options = options ? options : {};
  options.env = options.env ? options.env : { ... process.env };
  return _execFile('/bin/sh', [ '-c', '. otel.sh\n' + file + ' "$@"', 'node' ].concat(args ? args : []), options, callback);
}
*/

function shell_propagator_inject(env) {
  let carrier = {};
  try {
    let opentelemetry_api = require('@opentelemetry/api');
    require('./deep.propagator.js').inject(opentelemetry_api.context.active(), carrier, opentelemetry_api.defaultTextMapSetter);
  } catch (err) {
    if (err.code != 'MODULE_NOT_FOUND') {
      throw err;
    }
  }
  env.TRACEPARENT = carrier.traceparent || process.env.TRACEPARENT || '';
  env.TRACESTATE = carrier.tracestate || process.env.TRACESTATE || '';
  if (carrier.b3 || process.env.B3) env.B3 = carrier.b3 || process.env.B3;
  if (carrier.baggage || process.env.BAGGAGE) env.BAGGAGE = carrier.baggage || process.env.BAGGAGE;
  Object.entries(process.env).filter(([key]) => key.startsWith('OTEL_')).forEach(([key, value]) => env[key] = value);
}

