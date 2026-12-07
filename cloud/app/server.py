import json
import shutil
from urllib.parse import quote
import os
import re
import secrets
import subprocess
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen

ROLE = os.environ['SERVICE_ROLE']
SHARED = Path('/books')
JOB = re.compile(r'[0-9a-f]{32}')
BOOK = re.compile(r'[0-9]+:[a-zA-Z0-9]+')
ASSETS = Path('/app/web')


def command(args, timeout=180):
    result = subprocess.run(args, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        detail = result.stderr.strip()
        if 'not logged in to WeRead' in detail:
            raise ValueError('微信读书尚未扫码授权。可先保存文件，再用微信读书打开。')
        if args[:2] == ['zlib', 'download'] and result.returncode == 4:
            detail += '\n下载连接失败。请在服务器运行 zlib 容器的 doctor 命令重新检测地址。'
        raise ValueError(detail[-1200:] or '命令执行失败')
    return result.stdout


def login(data):
    email, password = data.get('email'), data.get('password')
    if not isinstance(email, str) or '@' not in email or not isinstance(password, str) or not password:
        raise ValueError('请填写邮箱和密码')
    try:
        result = subprocess.run(['zlib', 'login', '--domain', 'https://zlib.bz',
                                 '--email', email, '--password', password],
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        raise ValueError('登录服务暂时无法连接') from None
    if result.returncode:
        raise ValueError('登录失败，请检查账号或服务连接')
    return {'message': '云端登录成功'}


def search(data):
    query = data.get('query')
    if not isinstance(query, str) or not 1 <= len(query) <= 200 or query.startswith('-'):
        raise ValueError('请输入有效的书名、作者或 ISBN')
    result = json.loads(command(['zlib', 'search', query, '--ext', 'epub', '--ext',
                                 'pdf', '--count', '10', '--json']))
    return [
        {key: book.get(key) for key in
         ('id', 'name', 'title', 'authors', 'translators', 'isbn', 'cover', 'extension', 'year')}
        for book in result['books'] if BOOK.fullmatch(book.get('id') or '')
    ]


def download(data):
    book_id = data.get('id')
    if not isinstance(book_id, str) or not BOOK.fullmatch(book_id):
        raise ValueError('请选择书籍')
    job = secrets.token_hex(16)
    with tempfile.TemporaryDirectory(dir=SHARED) as staging:
        entry = json.loads(command(['zlib', 'download', book_id, '--dir', staging, '--json']))
        path = Path(entry['path']).resolve()
        if path.parent != Path(staging).resolve() or not path.is_file():
            raise ValueError('下载返回的文件无效')
        folder = SHARED / job
        folder.mkdir()
        path.rename(folder / path.name)
    return {'job': job, 'name': path.name}


def book_file(data):
    job = data.get('job')
    if not isinstance(job, str) or not JOB.fullmatch(job):
        raise ValueError('无效的书籍编号')
    folder = SHARED / job
    if not folder.is_dir():
        raise ValueError('未找到下载文件')
    files = [path for path in folder.iterdir() if path.is_file() and not path.is_symlink()]
    if len(files) != 1:
        raise ValueError('下载文件不完整')
    return files[0]


def weread(data):
    receipt = json.loads(command(['zlib', 'weread', 'import', str(book_file(data)), '--json']))
    if receipt.get('already_existed'):
        return {'message': '微信读书书架已有这本书'}
    if not receipt.get('book_id'):
        raise ValueError('微信读书未返回书籍编号，请先查看书架')
    return {'message': '已导入微信读书'}


def dropbox(data):
    path = book_file(data)
    provider = data.get('provider')
    names = {'dropbox':'Dropbox','onedrive':'OneDrive','jianguoyun':'坚果云','webdav':'WebDAV','gdrive':'Google Drive','baidu':'百度网盘'}
    if not isinstance(provider,str) or provider not in names:
        raise ValueError('请先选择网盘')
    args = ['rclone','--config','/config/rclone.conf']
    if provider + ':' not in command(args + ['listremotes']).splitlines():
        raise ValueError(names[provider] + ' 尚未连接。可先保存到手机，再用系统分享导入。')
    remote = f'{provider}:电子书/{path.parent.name[:8]}/{path.name}'
    try:
        command(args + ['copyto',str(path),remote])
    except (ValueError, subprocess.TimeoutExpired):
        raise ValueError('上传未确认，请检查网盘授权和剩余空间') from None
    return {'message': f'已上传到 {names[provider]} 的电子书文件夹'}


def relay(service, action, data):
    request = Request(f'http://{service}:8000/{action}', json.dumps(data).encode(),
                      {'Content-Type': 'application/json'})
    try:
        with urlopen(request, timeout=195) as response:
            return json.load(response)
    except HTTPError as error:
        raise ValueError(json.load(error).get('error', '服务请求失败')) from error
    except (URLError, TimeoutError) as error:
        raise ValueError(f'{service} 容器暂时不可用') from error


WEB_ROUTES = {
    '/login': ('zlibrary', 'login'),
    '/search': ('zlibrary', 'search'), '/download': ('zlibrary', 'download'),
    '/weread': ('weread', 'deliver'), '/dropbox': ('dropbox', 'deliver'),
}
WORKER_ROUTES = {
    'zlibrary': {'/login': login, '/search': search, '/download': download},
    'weread': {'/deliver': weread},
    'dropbox': {'/deliver': dropbox},
}


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body, mime):
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == '/health':
            self.reply(200, b'ok\n', 'text/plain')
        elif ROLE == 'web' and self.path == '/':
            self.reply(200, (ASSETS / 'index.html').read_bytes(), 'text/html; charset=utf-8')
        else:
            self.send_error(404)

    def do_POST(self):
        if ROLE == 'web':
            host = self.headers.get('Host', '')
            local = re.fullmatch(r'(127[.]0[.]0[.]1|localhost)(:[0-9]+)?', host)
            mobile = (host == os.getenv('MOBILE_HOST') and host.endswith('.ts.net')
                      and bool(os.getenv('MOBILE_USER'))
                      and self.headers.get('Tailscale-User-Login') == os.getenv('MOBILE_USER'))
            if not (local or mobile) or self.headers.get('Origin') != ('https://' if mobile else 'http://') + host:
                self.send_error(403)
                return
            if self.path != '/file' and self.path not in WEB_ROUTES:
                self.send_error(404)
                return
        elif self.path not in WORKER_ROUTES[ROLE]:
            self.send_error(404)
            return
        status = 200
        try:
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= 4096:
                raise ValueError('请求大小无效')
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict):
                raise ValueError('请求格式无效')
            if ROLE == 'web':
                if self.path == '/file':
                    path = book_file(data)
                    with path.open('rb') as stream:
                        self.send_response(200)
                        self.send_header('Content-Disposition', "attachment; filename*=UTF-8''" + quote(path.name))
                        self.send_header('Content-Type','application/octet-stream')
                        self.send_header('Cache-Control','no-store')
                        self.send_header('Content-Length',str(os.fstat(stream.fileno()).st_size))
                        self.end_headers()
                        shutil.copyfileobj(stream,self.wfile)
                    return
                service, action = WEB_ROUTES[self.path]
                result = relay(service, action, data)
            else:
                result = WORKER_ROUTES[ROLE][self.path](data)
        except (OSError, ValueError, KeyError, subprocess.TimeoutExpired) as error:
            result, status = {'error': str(error)}, 400
        self.reply(status, json.dumps(result, ensure_ascii=False).encode(), 'application/json; charset=utf-8')


if __name__ == '__main__':
    ThreadingHTTPServer(('0.0.0.0', 8000), Handler).serve_forever()
