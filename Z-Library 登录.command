#!/bin/zsh
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
if ! command -v zlib >/dev/null || ! command -v python3 >/dev/null; then
  print -u2 '需要先安装 zlib CLI 和 Python 3。请查看项目 README。'
  exit 1
fi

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
print "正在连接 $domain，请按终端提示输入要使用的账号。"
if zlib login --domain "$domain"; then
  print '登录成功。回到找书助手页面，重新搜索即可。'
else
  print -u2 '登录没有完成。请查看上面的错误信息，或重新打开登录窗口再试。'
  exit 1
fi
