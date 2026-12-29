// A tiny executable that takes the place of another one, like a shell or node.
// It remembers the original command line in the environment, and then forwards
// all arguments to the step decorator. The target is defined at compile time.

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// forward [ forward arg1 arg2 NULL ] => EXECUTABLE [ EXECUTABLE ARG1 ARG2 arg1
// arg2 NULL ]

#ifndef EXECUTABLE
#error must define executable
#endif

#define STR(s) XSTR(s)
#define XSTR(s) #s

int main(int argc, char **argv) {
  size_t total_length = 0;
  for (int j = 0; j < argc; j++)
    total_length += strlen(argv[j]) + 1;
  char *original_command = (char *)malloc(total_length);
  if (!original_command) {
    perror("malloc failed");
    return 1;
  }
  original_command[0] = '\0';
  // strcat is bounded: the buffer holds all arguments, one separator after each
  // of them and the terminator (see total_length above).
  for (int j = 0; j < argc; j++) {
    strcat(original_command, argv[j]); // NOLINT(runtime/printf)
    if (j < argc - 1) {
      strcat(original_command, " "); // NOLINT(runtime/printf)
    }
  }
  setenv("OTEL_SHELL_COMMAND_OVERRIDE", original_command, 1);
  free(original_command);

  int new_argc = argc;
#ifdef ARG1
  new_argc++;
#endif
#ifdef ARG2
  new_argc++;
#endif

  char **new_argv = (char **)calloc((size_t)new_argc + 1, sizeof(char *));
  if (!new_argv) {
    perror("calloc failed");
    return 1;
  }
  int i = 0;
  new_argv[i++] = STR(EXECUTABLE);
#ifdef ARG1
  new_argv[i++] = STR(ARG1);
#endif
#ifdef ARG2
  new_argv[i++] = STR(ARG2);
#endif
  for (int j = 1; j < argc; j++) {
    new_argv[i++] = argv[j];
  }
  new_argv[i++] = NULL;

  execv(STR(EXECUTABLE), new_argv);
  perror("execv failed");
  free(new_argv);
  return 1;
}
