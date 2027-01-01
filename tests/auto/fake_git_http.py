"""A git server via HTTP for tests.

It serves the bare repositories in <directory> with git-http-backend, allows
everybody to push, and writes its port to <directory>/http_port.
"""

import http.server
import os
import subprocess  # nosec B404
import sys

directory = sys.argv[1]


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *args):
        pass

    def body(self):
        if self.headers.get('Transfer-Encoding') != 'chunked':
            return self.rfile.read(int(self.headers.get('Content-Length') or 0))
        data = b''
        while True:
            size = int(self.rfile.readline(), 16)
            data += self.rfile.read(size)
            self.rfile.readline()
            if size == 0:
                return data

    def handle_request(self):
        path, _, query = self.path.partition('?')
        body = self.body()
        environment = {
            **os.environ,
            'GIT_PROJECT_ROOT': directory,
            'GIT_HTTP_EXPORT_ALL': '1',
            'REMOTE_USER': 'test',
            'REMOTE_ADDR': '127.0.0.1',
            'REQUEST_METHOD': self.command,
            'PATH_INFO': path,
            'QUERY_STRING': query,
            'CONTENT_TYPE': self.headers.get('Content-Type') or '',
            'CONTENT_LENGTH': str(len(body)),
            'HTTP_CONTENT_ENCODING': self.headers.get('Content-Encoding') or '',
        }
        # the command is fixed, and only a test on this machine talks to the server
        output = subprocess.run(['git', 'http-backend'], input=body, env=environment, stdout=subprocess.PIPE, check=False).stdout  # nosec B603 B607
        headers, _, content = output.partition(b'\r\n\r\n')
        headers = [line.split(': ', 1) for line in headers.decode().split('\r\n') if ': ' in line]
        self.send_response(int(dict(headers).get('Status', '200').split(' ')[0]))
        for name, value in headers:
            if name not in ('Status', 'Content-Length'):
                self.send_header(name, value)
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    do_GET = handle_request
    do_POST = handle_request


server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
with open(os.path.join(directory, 'http_port'), 'w') as file:
    file.write(str(server.server_port))
server.serve_forever()
