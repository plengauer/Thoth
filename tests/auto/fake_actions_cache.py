"""A fake of the actions cache service for tests.

It stores uploaded archives by key in <directory>/blobs and lists finalized
keys in <directory>/keys. Its port is written to <directory>/port.
"""

import http.server
import json
import os
import sys
import urllib.parse

directory = sys.argv[1]


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def body(self):
        return self.rfile.read(int(self.headers.get('Content-Length') or 0))

    def reply(self, value):
        data = json.dumps(value).encode()
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        request = json.loads(self.body())
        authorization = self.headers.get('Authorization')
        if authorization != 'Bearer token' or not request.get('version'):
            return self.reply({'ok': False})
        if self.path.endswith('/CreateCacheEntry'):
            port = self.server.server_port
            key = urllib.parse.quote(request['key'])
            url = f'http://127.0.0.1:{port}/blobs/{key}'
            return self.reply({'ok': True, 'signed_upload_url': url})
        if self.path.endswith('/FinalizeCacheEntryUpload'):
            blob = os.path.join(directory, 'blobs', request['key'])
            if os.path.getsize(blob) != int(request['size_bytes']):
                return self.reply({'ok': False})
            with open(os.path.join(directory, 'keys'), 'a') as file:
                file.write(request['key'] + '\n')
            return self.reply({'ok': True, 'entry_id': 1})

    def do_PUT(self):
        data = self.body()
        if self.headers.get('x-ms-blob-type') == 'BlockBlob':
            name = urllib.parse.unquote(self.path.split('/')[-1])
            with open(os.path.join(directory, 'blobs', name), 'wb') as file:
                file.write(data)
        self.send_response(201)
        self.send_header('Content-Length', '0')
        self.end_headers()


server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
with open(os.path.join(directory, 'port'), 'w') as file:
    file.write(str(server.server_port))
server.serve_forever()
