import http.server, json, os, sys, urllib.parse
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
        if self.headers.get('Authorization') != 'Bearer token' or not request.get('version'):
            return self.reply({'ok': False})
        if self.path.endswith('/CreateCacheEntry'):
            return self.reply({'ok': True, 'signed_upload_url': 'http://127.0.0.1:%d/blobs/%s' % (self.server.server_port, urllib.parse.quote(request['key']))})
        if self.path.endswith('/FinalizeCacheEntryUpload'):
            if os.path.getsize(os.path.join(directory, 'blobs', request['key'])) != int(request['size_bytes']):
                return self.reply({'ok': False})
            with open(os.path.join(directory, 'keys'), 'a') as file:
                file.write(request['key'] + '\n')
            return self.reply({'ok': True, 'entry_id': 1})
    def do_PUT(self):
        data = self.body()
        if self.headers.get('x-ms-blob-type') == 'BlockBlob':
            with open(os.path.join(directory, 'blobs', urllib.parse.unquote(self.path.split('/')[-1])), 'wb') as file:
                file.write(data)
        self.send_response(201)
        self.send_header('Content-Length', '0')
        self.end_headers()
server = http.server.HTTPServer(('127.0.0.1', 0), Handler)
with open(os.path.join(directory, 'port'), 'w') as file:
    file.write(str(server.server_port))
server.serve_forever()
