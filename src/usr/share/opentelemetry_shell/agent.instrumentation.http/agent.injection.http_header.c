// A library preloaded into curl and wget to give every request its own span.
// The command line only allows the same headers for all requests of a call.
// So this intercepts outgoing data (plain, encrypted, HTTP/2), starts a span
// per request, replaces the propagation headers, and hands the span
// over to the shell instrumentation, which completes it.

#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int otel_span_start(FILE *sdk, const char *type, const char *name) {
  size_t buffer_size = 1024 * 4;
  char *buffer = (char *)calloc(buffer_size, sizeof(char));
  if (!buffer)
    return -1;

  char *traceparent = getenv("TRACEPARENT");
  char *tracestate = getenv("TRACESTATE");
  char *b3 = getenv("B3");
  char *sdk_response = tmpnam(NULL); // this is unsafe, i know
  if (mkfifo(sdk_response, 0666) != 0) {
    free(buffer);
    return -1;
  }

  memset(buffer, 0, buffer_size);
  snprintf(buffer, buffer_size, "SPAN_START %s %s %s %s %s %s %s\n",
           sdk_response, traceparent ? traceparent : "",
           tracestate ? tracestate : "", b3 ? b3 : "", "auto", type, name);
  fwrite(buffer, sizeof(char), strlen(buffer), sdk);
  fflush(sdk);

  memset(buffer, 0, buffer_size);
  int response_file = open(sdk_response, O_RDONLY);
  read(response_file, buffer, buffer_size);
  close(response_file);
  int span_handle = atoi(buffer);

  remove(sdk_response);
  free(buffer);
  return span_handle;
}

char *otel_context(FILE *sdk, const char *command, int span_handle) {
  size_t buffer_size = 1024 * 4;
  char *buffer = (char *)calloc(buffer_size, sizeof(char));
  if (!buffer)
    return NULL;

  char *sdk_response = tmpnam(NULL); // this is unsafe, i know
  if (mkfifo(sdk_response, 0666) != 0) {
    free(buffer);
    return NULL;
  }

  memset(buffer, 0, buffer_size);
  snprintf(buffer, buffer_size, "%s %s %d\n", command, sdk_response,
           span_handle);
  fwrite(buffer, sizeof(char), strlen(buffer), sdk);
  fflush(sdk);

  memset(buffer, 0, buffer_size);
  int response_file = open(sdk_response, O_RDONLY);
  read(response_file, buffer, buffer_size);
  close(response_file);

  remove(sdk_response);
  return buffer;
}

int inject(char *buffer, size_t length) {
  char *traceparent = getenv("TRACEPARENT");
  char *b3 = getenv("B3");
  if (!traceparent && !b3)
    return 10;
  if (length == 24 && strcmp(buffer, "PRI * HTTP/2.0\r\n\r\nSM\r\n") == 0) {
    return 1;
  }
  char *line_end = strchr(buffer, '\n');
  if (!line_end) {
    return 2;
  }
  *line_end = '\0';
  if (!strstr(buffer, " HTTP/")) {
    *line_end = '\n';
    return 3;
  }
  *line_end = '\n';

  buffer = line_end + 1;
  line_end = strchr(buffer, '\n');
  FILE *sdk = NULL;
  int span_handle = -1;
  int result = 9;
  while (!!line_end && line_end - buffer > 1) {
    *line_end = '\0';
    const char *name = NULL;
    const char *command = NULL;
    if (traceparent && *traceparent &&
        strstr(buffer, "traceparent: ") == buffer &&
        !!strstr(buffer, traceparent)) {
      name = "traceparent: ";
      command = "SPAN_TRACEPARENT";
    } else if (b3 && *b3 && strstr(buffer, "b3: ") == buffer &&
               !!strstr(buffer, b3)) {
      name = "b3: ";
      command = "SPAN_B3";
    }
    if (name) {
      if (!sdk) {
        char *sdk_pipe = getenv("OTEL_SHELL_INJECT_HTTP_SDK_PIPE");
        char *handle_file = getenv("OTEL_SHELL_INJECT_HTTP_HANDLE_FILE");
        if (!sdk_pipe || !handle_file)
          return 4;
        sdk = fopen(sdk_pipe, "a+");
        if (!sdk)
          return 4;
        span_handle = otel_span_start(sdk, "CLIENT", "HTTP");
        if (span_handle < 0)
          return 5;
        for (int i = 0; i < 1000 && access(handle_file, F_OK) == 0; i++)
          usleep(10 * 1000);
        char span_handle_string[16];
        memset(span_handle_string, 0, 16);
        snprintf(span_handle_string, sizeof(span_handle_string), "%d",
                 span_handle);
        FILE *storage = fopen(handle_file, "w");
        if (!storage)
          return 6;
        fwrite(span_handle_string, sizeof(char), strlen(span_handle_string),
               storage);
        fclose(storage);
      }
      char *value = otel_context(sdk, command, span_handle);
      if (!value)
        return 7;
      if (strlen(name) + strlen(value) + 1 == strlen(buffer)) {
        snprintf(buffer, strlen(buffer) + 1, "%s%s\r", name, value);
        result = 0;
      }
      free(value);
    }
    *line_end = '\n';
    buffer = line_end + 1;
    line_end = strchr(buffer, '\n');
  }

  if (sdk)
    fclose(sdk); // this will leak on some early aborts, process terminate
                 // will clean it up
  return result;
}

int inject_safely(char *buffer, size_t length) {
  if (length < 2)
    return 11;
  char last = buffer[length - 1];
  buffer[length - 1] = '\0';
  int result = inject(buffer, length);
  buffer[length - 1] = last;
  return result;
}

ssize_t (*original_write)(int fd, const void *buf, size_t count);
ssize_t write(int fd, const void *buf, size_t count) {
  if (fd > 2 && count > 1) {
    char *copy = (char *)malloc(count);
    if (copy) {
      memcpy(copy, buf, count);
      if (inject_safely(copy, count) == 0) {
        ssize_t result = original_write(fd, copy, count);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_write(fd, buf, count);
}

ssize_t (*original_send)(int sockfd, const void *buf, size_t len, int flags);
ssize_t send(int sockfd, const void *buf, size_t len, int flags) {
  if (len > 1) {
    char *copy = (char *)malloc(len);
    if (copy) {
      memcpy(copy, buf, len);
      if (inject_safely(copy, len) == 0) {
        ssize_t result = original_send(sockfd, copy, len, flags);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_send(sockfd, buf, len, flags);
}

int (*original_SSL_write)(void *ssl, const void *buf, int num);
int SSL_write(void *ssl, const void *buf, int num) {
  if (num > 1) {
    char *copy = (char *)malloc((size_t)num);
    if (copy) {
      memcpy(copy, buf, (size_t)num);
      if (inject_safely(copy, (size_t)num) == 0) {
        int result = original_SSL_write(ssl, copy, num);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_SSL_write(ssl, buf, num);
}

ssize_t (*original_gnutls_record_send)(void *session, const void *data,
                                       size_t data_size);
ssize_t gnutls_record_send(void *session, const void *data, size_t data_size) {
  if (data_size > 1) {
    char *copy = (char *)malloc(data_size);
    if (copy) {
      memcpy(copy, data, data_size);
      if (inject_safely(copy, data_size) == 0) {
        ssize_t result = original_gnutls_record_send(session, copy, data_size);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_gnutls_record_send(session, data, data_size);
}

ssize_t (*original_gnutls_record_send2)(void *session, const void *data,
                                        size_t data_size, size_t pad,
                                        unsigned flags);
ssize_t gnutls_record_send2(void *session, const void *data, size_t data_size,
                            size_t pad, unsigned flags) {
  if (data_size > 1) {
    char *copy = (char *)malloc(data_size);
    if (copy) {
      memcpy(copy, data, data_size);
      if (inject_safely(copy, data_size) == 0) {
        ssize_t result =
            original_gnutls_record_send2(session, copy, data_size, pad, flags);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_gnutls_record_send2(session, data, data_size, pad, flags);
}

ssize_t (*original_gnutls_record_send_range)(void *session, const void *data,
                                             size_t data_size,
                                             const void *range);
ssize_t gnutls_record_send_range(void *session, const void *data,
                                 size_t data_size, const void *range) {
  if (data_size > 1) {
    char *copy = (char *)malloc(data_size);
    if (copy) {
      memcpy(copy, data, data_size);
      if (inject_safely(copy, data_size) == 0) {
        ssize_t result =
            original_gnutls_record_send_range(session, copy, data_size, range);
        free(copy);
        return result;
      }
      free(copy);
    }
  }
  return original_gnutls_record_send_range(session, data, data_size, range);
}

int (*original_nghttp2_submit_request)(void *session, void *pri_spec, void *nva,
                                       size_t nvlen, void *data_prd,
                                       void *stream_user_data);
int nghttp2_submit_request(void *session, void *pri_spec, void *nva,
                           size_t nvlen, void *data_prd,
                           void *stream_user_data) {
  char *sdk_pipe = getenv("OTEL_SHELL_INJECT_HTTP_SDK_PIPE");
  char *handle_file = getenv("OTEL_SHELL_INJECT_HTTP_HANDLE_FILE");
  if (!sdk_pipe || !handle_file)
    return original_nghttp2_submit_request(session, pri_spec, nva, nvlen,
                                           data_prd, stream_user_data);
  FILE *sdk = NULL;
  int span_handle = -1;
  for (size_t index = 0; index < nvlen; index++) {
    void *nv =
        nva + (sizeof(void *) * 2 + sizeof(size_t) * 2 + 8) *
                  index; // we are guessing struct layouts here, hella scary!
    char *key = *(char **)nv;
    nv += sizeof(char *);
    char *value = *(char **)nv;
    nv += sizeof(char *);
    size_t keylen = *(size_t *)nv;
    nv += sizeof(size_t);
    size_t valuelen = *(size_t *)nv;
    nv += sizeof(size_t);
    char *my_key = (char *)calloc(keylen + 1, sizeof(char));
    char *my_value = (char *)calloc(valuelen + 1, sizeof(char));
    if (!my_key || !my_value) {
      free(my_key);
      free(my_value);
      break;
    }
    memcpy(my_key, key, keylen);
    memcpy(my_value, value, valuelen);
    my_key[keylen] = '\0';
    my_value[valuelen] = '\0';
    if (strcmp(my_key, "traceparent") == 0 || strcmp(my_key, "b3") == 0) {
      if (!sdk) {
        sdk = fopen(sdk_pipe, "a+");
        if (!sdk)
          break;
        span_handle = otel_span_start(sdk, "CLIENT", "HTTP");
        if (span_handle < 0)
          break;
        for (int i = 0; i < 1000 && access(handle_file, F_OK) == 0; i++)
          usleep(10 * 1000);
        char span_handle_string[16];
        memset(span_handle_string, 0, 16);
        snprintf(span_handle_string, sizeof(span_handle_string), "%d",
                 span_handle);
        FILE *storage = fopen(handle_file, "w");
        if (!storage)
          break;
        fwrite(span_handle_string, sizeof(char), strlen(span_handle_string),
               storage);
        fclose(storage);
      }
      char *context = otel_context(
          sdk, strcmp(my_key, "b3") == 0 ? "SPAN_B3" : "SPAN_TRACEPARENT",
          span_handle);
      if (!context)
        break;
      if (strlen(context) == valuelen)
        memcpy(value, context, valuelen);
      free(context);
    }
    free(my_key);
    free(my_value);
  }
  if (sdk)
    fclose(sdk);
  return original_nghttp2_submit_request(session, pri_spec, nva, nvlen,
                                         data_prd, stream_user_data);
}

__attribute__((constructor)) void init() {
  original_write = dlsym(RTLD_NEXT, "write");
  original_send = dlsym(RTLD_NEXT, "send");
  original_SSL_write = dlsym(RTLD_NEXT, "SSL_write");
  original_gnutls_record_send = dlsym(RTLD_NEXT, "gnutls_record_send");
  original_gnutls_record_send2 = dlsym(RTLD_NEXT, "gnutls_record_send2");
  original_gnutls_record_send_range =
      dlsym(RTLD_NEXT, "gnutls_record_send_range");
  original_nghttp2_submit_request = dlsym(RTLD_NEXT, "nghttp2_submit_request");
}
