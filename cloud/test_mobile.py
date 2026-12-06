import os, threading, unittest
from http.client import HTTPConnection
from unittest.mock import patch
with patch.dict(os.environ, SERVICE_ROLE="web"):
    from app import server

class Mobile(unittest.TestCase):
    def test_access(self):
        with patch.dict(os.environ, MOBILE_HOST='reader.example.ts.net', MOBILE_USER='owner'), patch.object(server,'ROLE','web'), patch.object(server,'relay',return_value={}) as relay, server.ThreadingHTTPServer(('127.0.0.1',0),server.Handler) as http:
            threading.Thread(target=http.serve_forever, daemon=True).start()
            try:
                for who,origin,expected in [('', 'https://reader.example.ts.net',403),('other','https://reader.example.ts.net',403),('owner','https://evil.example',403),('owner','https://reader.example.ts.net',200)]:
                    for path in ['/login','/search']:
                        con=HTTPConnection(*http.server_address,timeout=3)
                        con.request('POST',path,'{}',{'Host':'reader.example.ts.net','Origin':origin,'Tailscale-User-Login':who})
                        self.assertEqual(con.getresponse().status,expected)
                        con.close()
                self.assertEqual(relay.call_count,2)
            finally:
                http.shutdown()

if __name__=='__main__':
    unittest.main()
