#!/bin/zsh
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
zlib_login() {
if ! command -v zlib >/dev/null || ! command -v python3 >/dev/null; then
  print -u2 '需要先安装 zlib CLI 和 Python 3。请查看项目 README。'
  exit 1
fi

if [[ "$#" -gt 1 || ( "$#" -eq 1 && "$1" != '--recheck' ) ]]; then
  print -u2 '用法：找书助手.command [--recheck]'
  exit 2
fi

recheck_marker="$HOME/Library/Application Support/Book Shelf Bridge/domain-recheck"
configured_domain=$(zlib config --json | python3 -c '
import json, re, sys
for setting in json.load(sys.stdin):
    address = setting.get("value", "")
    if setting.get("key") == "ZLIB_DOMAIN" and isinstance(address, str):
        if re.fullmatch(r"https://[a-zA-Z0-9.-]+", address):
            print(address)
            break
' 2>/dev/null)
domain="$configured_domain"

if [[ -z "$domain" || -f "$recheck_marker" || "${1:-}" == '--recheck' ]]; then
  print '正在检测可用的 Z-Library 地址，请稍候…'
  if ! report=$(zlib doctor --json); then
    print -u2 '域名检测失败。请检查网络后重试。当前登录状态未改动。'
    exit 1
  fi

  if ! addresses=$(python3 -c '
import json, re, sys
for entry in json.load(sys.stdin):
    address = entry.get("domain", "")
    if entry.get("status") == "healthy" and re.fullmatch(r"https://[a-zA-Z0-9.-]+", address):
        print(address)
' <<< "$report"); then
    print -u2 '无法读取检测结果。请检查 zlib CLI 版本。'
    exit 1
  fi
  if [[ -z "$addresses" ]]; then
    print -u2 '没有检测到可用地址。请检查网络后重试。当前登录状态未改动。'
    exit 1
  fi

  domains=("${(@f)addresses}")
  if [[ -f "$recheck_marker" && -n "$configured_domain" ]]; then
    for candidate in "${domains[@]}"; do
      if [[ "$candidate" == "$configured_domain" ]]; then
        rm -f -- "$recheck_marker"
        print '当前地址已重新验证可用。请回到找书助手重试下载。'
        exit 0
      fi
    done
  fi
  domain=''
  if (( ${#domains} == 1 )); then
    domain="${domains[1]}"
  else
    PS3='输入可用地址的编号并按回车（Control+C 取消）：'
    select domain in "${domains[@]}"; do
      [[ -n "$domain" ]] && break
      print '请选择列表里的编号。'
    done
  fi
  [[ -n "$domain" ]] || exit 1
else
  print "使用本机已保存的地址：$domain"
fi

print "正在连接 $domain，请按终端提示输入要使用的账号。"
if zlib login --domain "$domain"; then
  rm -f -- "$recheck_marker"
  print '登录成功。回到找书助手页面，重新搜索即可。'
else
  print -u2 '登录没有完成。请查看上面的错误信息，或重新打开登录窗口再试。'
  exit 1
fi
}

case "${1:-}" in
  --zlib-login) shift; zlib_login "$@"; exit $? ;;
  --recheck) zlib_login "$@"; exit $? ;;
  --weread-login) exec zlib weread login ;;
  '') ;;
  *) print -u2 '用法：找书助手.command [--recheck]'; exit 2 ;;
esac

exec python3 - "${0:A}" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import urlsplit
import html, json, os, re, secrets, shlex, shutil, subprocess, sys, tempfile, webbrowser

key = secrets.token_urlsafe(24)
home = Path.home()
launcher = Path(sys.argv[1])
recheck_marker = home / 'Library/Application Support/Book Shelf Bridge/domain-recheck'
dropboxes = sorted((home / 'Library/CloudStorage').glob('Dropbox*'))
dropboxes += [home / 'Dropbox'] if (home / 'Dropbox').is_dir() else []
books = {}
page = r"""<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>找书助手</title><style>
*{box-sizing:border-box}
body{margin:0;background:#f3efe6;color:#292d26;font:16px system-ui,sans-serif}
main{max-width:1020px;margin:0 auto;padding:clamp(24px,6vw,70px) 24px}
h1{font-family:Georgia,"Songti SC",serif;font-size:clamp(38px,7vw,64px);letter-spacing:-.045em;margin:0 0 24px}
form,article{background:#fffdf8;border:1px solid #ded8cb;border-radius:18px}
form{padding:20px;margin-bottom:18px}.controls{display:flex;flex-wrap:wrap;gap:10px}
input,select,button,a{font:inherit}input{flex:1;min-width:min(100%,250px);padding:12px;border:1px solid #a39f91;border-radius:8px;background:#fff}
button,a{padding:12px 15px;border-radius:8px}button{border:0;background:#24493b;color:white;cursor:pointer}button:disabled{opacity:.5;cursor:default}
a{display:inline-block;color:#24493b;background:#eaf0e6;text-decoration:none}
label,select{color:#454d41}select{max-width:100%;padding:6px;border:1px solid #a39f91;border-radius:6px;background:#fffdf8}
#results{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,375px),1fr));gap:16px}
article{display:grid;grid-template-columns:92px minmax(0,1fr);align-items:start;gap:16px;padding:17px}
.cover{width:92px;aspect-ratio:2/3;border-radius:5px;background:#e8dbc3;color:#574534;display:grid;place-items:center;text-align:center;padding:8px;overflow:hidden;position:relative;font:13px Georgia,"Songti SC",serif}
.cover img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover}
article h2{margin:0 0 9px;font-size:19px;line-height:1.25;overflow-wrap:anywhere}
article dl{display:grid;grid-template-columns:max-content minmax(0,1fr);gap:4px 8px;margin:0;font-size:13px}
dt{color:#666257}dd{margin:0;overflow-wrap:anywhere}
article p{margin:10px 0;color:#555;font-size:13px}article button{padding:8px 10px;font-size:14px}
#status{white-space:pre-wrap;overflow-wrap:anywhere}</style>
<main><h1>找书助手</h1>
<form id="search"><div class="controls"><input id="query" placeholder="输入书名、作者、译者或 ISBN" required aria-label="书名、作者、译者或 ISBN">
<button>搜索电子书</button><a id="douban" target="_blank" rel="noopener" href="https://book.douban.com/">去豆瓣查书</a></div></form>
<label>云盘同步位置 <select id="folder" aria-describedby="folder-help">__FOLDERS__</select></label>
<button id="zlib-login" type="button">Z-Library 登录 / 换号</button>
<button id="pick" type="button">选择同步文件夹</button> <button id="login" type="button">微信读书扫码登录</button>
<p id="folder-help">第一次点「下载并推送」时，助手会在所选同步目录里自动新建「电子书」文件夹。已有该文件夹时会直接使用。</p>
<p id="status" role="status"></p><section id="results" aria-label="搜索结果"></section></main>
<script>
const form = document.querySelector('#search'), query = document.querySelector('#query');
const status = document.querySelector('#status'), results = document.querySelector('#results');
const folder = document.querySelector('#folder');
const downloads = () => results.querySelectorAll('button[data-download]');
status.textContent = folder.disabled ? '请先选择云盘客户端正在同步的文件夹。' : '';
document.querySelector('#pick').onclick = async event => {
  const button = event.currentTarget;
  button.disabled = true;
  try {
    const selected = await call('folder', {});
    if (!selected) return;
    if (folder.disabled) folder.replaceChildren();
    let option = [...folder.options].find(item => item.value === String(selected.index));
    if (!option) {
      option = new Option(selected.path, selected.index);
      folder.add(option);
    }
    folder.disabled = false;
    folder.value = selected.index;
    downloads().forEach(item => item.disabled = item.textContent === '已处理');
    status.textContent = '已选择同步文件夹。';
  } catch (error) { status.textContent = error.message; }
  finally { button.disabled = false; }
};
document.querySelector('#zlib-login').onclick = async event => {
  const button = event.currentTarget;
  button.disabled = true;
  try {
    await call('zlib-login', {});
    status.textContent = '请在新打开的终端完成登录。成功后回到这里重新搜索。';
  } catch (error) { status.textContent = error.message; }
  finally { button.disabled = false; }
};
document.querySelector('#login').onclick = async () => {
  try { await call('login', {}); status.textContent = '请用微信扫描终端窗口里的二维码。'; }
  catch (error) { status.textContent = error.message; }
};
query.oninput = () => {
  document.querySelector('#douban').href = query.value.trim()
    ? 'https://search.douban.com/book/subject_search?search_text=' + encodeURIComponent(query.value.trim())
    : 'https://book.douban.com/';
};
async function call(action, data) {
  const response = await fetch(location.pathname + '/' + action, {
    method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify(data)
  });
  const result = await response.json();
  if (!response.ok) throw new Error(result.error);
  return result;
}
form.onsubmit = async event => {
  event.preventDefault();
  const button = form.querySelector('button');
  button.disabled = true; results.replaceChildren(); status.textContent = '正在搜索…';
  try {
    const list = await call('search', {query:query.value.trim()});
    status.textContent = list.length ? (folder.disabled ? '请选择云盘同步文件夹。' : '') : '没有找到结果。';
    for (const book of list) {
      const card = document.createElement('article'), title = document.createElement('h2');
      const meta = document.createElement('p'), download = document.createElement('button');
      const cover = document.createElement('div'), info = document.createElement('div');
      cover.className = 'cover';
      cover.textContent = '暂无封面';
      if (book.cover) {
        const img = document.createElement('img');
        img.alt = book.title + '封面';
        img.loading = 'lazy';
        img.referrerPolicy = 'no-referrer';
        img.onerror = () => img.remove();
        img.src = book.cover;
        cover.append(img);
      }
      title.textContent = book.title;
      const fields = document.createElement('dl');
      for (const [label, value] of [['作者', book.authors], ['译者', book.translators], ['ISBN', book.isbn]]) {
        const term = document.createElement('dt'), description = document.createElement('dd');
        term.textContent = label;
        description.textContent = value || '未提供';
        fields.append(term, description);
      }
      meta.textContent = book.details;
      download.textContent = '下载并推送';
      download.dataset.download = '';
      download.disabled = folder.disabled;
      download.onclick = async () => {
        const buttons = [...document.querySelectorAll('button')];
        buttons.forEach(item => item.disabled = true);
        status.textContent = '正在下载并推送…';
        try {
          status.textContent = (await call('download', {id:book.id, folder:Number(folder.value)})).message;
          download.textContent = '已处理';
        } catch (error) { status.textContent = error.message; }
        finally { buttons.forEach(item => item.disabled = item.textContent === '已处理'); }
      };
      info.append(title, fields, meta, download);
      card.append(cover, info); results.append(card);
    }
  } catch (error) { status.textContent = error.message; }
  finally { button.disabled = false; }
};
</script>"""

def run(args, timeout=90):
    return subprocess.run(['zlib', *args], capture_output=True, text=True, timeout=timeout)

def parse(result):
    if result.returncode:
        raise ValueError(result.stderr.strip() or 'zlib 命令失败。')
    return json.loads(result.stdout)

def field(value):
    if isinstance(value, list):
        return '、'.join(map(str, value))
    return str(value) if value else ''

def search(data):
    query = data['query'].strip()
    if not query or query.startswith('-') or len(query) > 200:
        raise ValueError('请输入有效的书名、作者或 ISBN。')
    result = run(['search', query, '--json', '--count', '10',
                  '--ext', 'epub', '--ext', 'pdf'])
    if result.returncode == 3:
        raise ValueError('请点「Z-Library 登录 / 换号」后重新搜索。')
    if result.returncode == 4:
        detail = result.stderr.strip()
        raise ValueError('无法连接当前 Z-Library 地址。' + (f'\n{detail}' if detail else ''))
    payload = parse(result)
    results = []
    for book in payload.get('books', []):
        book_id = book.get('id', '')
        if not re.fullmatch(r'[0-9]+:[a-zA-Z0-9]+', book_id):
            continue
        books[book_id] = book
        details = [book.get('publisher'), book.get('year'), book.get('language'),
                   (book.get('extension') or book.get('format') or '').upper(), book.get('size')]
        cover = book.get('cover') or ''
        results.append({
            'id': book_id,
            'title': book.get('name') or book.get('title') or '未知书名',
            'authors': field(book.get('authors') or book.get('author')),
            'translators': field(book.get('translators') or book.get('translator')),
            'isbn': field(book.get('isbn') or book.get('isbns') or book.get('isbn13') or book.get('isbn10')),
            'cover': cover if urlsplit(cover).scheme == 'https' else '',
            'details': ' · '.join(map(str, filter(None, details))),
        })
    return results

def select_folder(_data):
    result = subprocess.run([
        'osascript', '-e',
        'POSIX path of (choose folder with prompt "请选择云盘已设置同步的文件夹")',
    ], capture_output=True, text=True, timeout=180)
    if result.returncode:
        if '(-128)' in result.stderr:
            return None
        raise ValueError(result.stderr.strip() or '无法打开文件夹选择器。')
    path = Path(result.stdout.strip()).resolve()
    if not path.is_dir():
        raise ValueError('找不到选中的文件夹。')
    if path not in dropboxes:
        dropboxes.append(path)
    return {'index': dropboxes.index(path), 'path': str(path / '电子书')}

def open_terminal(mode):
    # Terminal opens a .command file in its own TTY for password input or QR display.
    fd, name = tempfile.mkstemp(prefix='book-shelf-login-', suffix='.command')
    command = Path(name)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as handle:
            handle.write('#!/bin/zsh\nrm -f -- "$0"\n')
            handle.write('exec ' + shlex.join(['/bin/zsh', str(launcher), mode]) + '\n')
        command.chmod(0o700)
        subprocess.run(['open', '-a', 'Terminal', str(command)], capture_output=True, check=True)
    except (OSError, subprocess.SubprocessError):
        command.unlink(missing_ok=True)
        raise
    return {'opened': True}

def open_weread_login(_data):
    return open_terminal('--weread-login')

def open_zlib_login(_data):
    return open_terminal('--zlib-login')

def deliver(data):
    book_id = data['id']
    index = data['folder']
    if book_id not in books or type(index) is not int or not 0 <= index < len(dropboxes):
        raise ValueError('请选择一个搜索结果和云盘同步文件夹。')
    root = dropboxes[index]
    if not root.is_dir():
        raise ValueError('云盘同步文件夹已不可用。请重新打开工具。')
    destination = root / '电子书'
    destination.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='book-delivery-') as staging:
        download = run(['download', book_id, '--dir', staging, '--json'], timeout=180)
        if download.returncode == 3:
            raise ValueError('请点「Z-Library 登录 / 换号」，登录后再重试下载。')
        if download.returncode == 4:
            try:
                recheck_marker.parent.mkdir(parents=True, exist_ok=True)
                recheck_marker.touch()
                open_zlib_login({})
            except (ValueError, OSError, subprocess.SubprocessError) as error:
                raise ValueError(f'下载连接失败，无法启动自动检测：{error}') from error
            raise ValueError('下载连接失败，已打开终端重新检测域名。请按终端提示操作，再手动重试。')
        result = parse(download)
        source = Path(result['path']).resolve()
        if source.parent != Path(staging).resolve() or not source.is_file():
            raise ValueError('下载返回的文件位置无效。')
        for suffix in range(1000):
            name = source.name if suffix == 0 else f'{source.stem} ({suffix}){source.suffix}'
            saved = destination / name
            try:
                with saved.open('xb') as handle:
                    try:
                        with source.open('rb') as reader:
                            shutil.copyfileobj(reader, handle)
                    except OSError:
                        saved.unlink()
                        raise
                break
            except FileExistsError:
                continue
        else:
            raise ValueError('同名文件太多，无法保存。')
        message = f'已保存到同步文件夹：{saved}。云端同步由你的云盘客户端完成。'
        try:
            receipt = parse(run(['weread', 'import', str(saved), '--json'], timeout=120))
            if receipt.get('already_existed'):
                return {'message': message + '\n微信读书书架已有这本书。'}
            if receipt.get('book_id'):
                return {'message': message + '\n微信读书已收到。'}
            return {'message': message + '\n微信读书未返回可核实的书籍编号，请查看书架。'}
        except (ValueError, OSError, subprocess.TimeoutExpired) as error:
            return {'message': message + f'\n微信读书推送未确认：{error}。请先查看书架。'}

class Handler(BaseHTTPRequestHandler):
    def send_data(self, code, content, kind):
        self.send_response(code)
        self.send_header('Content-Type', kind + '; charset=utf-8')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Length', str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def do_GET(self):
        if self.path != '/' + key:
            self.send_error(404)
            return
        options = ''.join(f'<option value="{i}">{html.escape(str(path / "电子书"))}</option>'
                          for i, path in enumerate(dropboxes))
        if not options:
            options = '<option>尚未选择</option>'
        content = page.replace('__FOLDERS__', options)
        if not dropboxes:
            content = content.replace('id="folder"', 'id="folder" disabled')
        self.send_data(200, content.encode(), 'text/html')

    def do_POST(self):
        routes = {
            '/' + key + '/search': search, '/' + key + '/download': deliver,
            '/' + key + '/folder': select_folder, '/' + key + '/login': open_weread_login,
            '/' + key + '/zlib-login': open_zlib_login,
        }
        if self.path not in routes or self.headers.get('Origin') != origin:
            self.send_error(403)
            return
        try:
            size = int(self.headers.get('Content-Length', '0'))
            if not 0 < size <= 4096:
                raise ValueError('请求大小无效。')
            data = json.loads(self.rfile.read(size))
            response = routes[self.path](data)
            code = 200
        except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as error:
            response, code = {'error': str(error)}, 400
        self.send_data(code, json.dumps(response, ensure_ascii=False).encode(), 'application/json')

    def log_message(self, *args):
        pass

if not shutil.which('zlib'):
    raise SystemExit('没有找到 zlib。请先安装 zlib-cli。')
with HTTPServer(('127.0.0.1', 0), Handler) as server:
    origin = f'http://127.0.0.1:{server.server_port}'
    url = f'{origin}/{key}'
    print(f'找书助手已启动：{url}\n使用时请保留此终端窗口，按 Control+C 退出。', flush=True)
    if os.environ.get('BOOK_ASSISTANT_NO_BROWSER') != '1':
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
PY
