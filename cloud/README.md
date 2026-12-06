# 云端部署

当前可单独启动网页容器。它提供豆瓣查询入口和启动检查。Z-Library、微信读书与 Dropbox 服务尚未接入。现有 Mac 桌面版可继续独立使用。

在安装 Docker Compose 的 Linux 服务器执行：

```sh
docker compose -f cloud/compose.yaml up -d web
curl -fsS http://127.0.0.1:8080/health
```

预期输出 `ok`。网页端口只绑定服务器回环地址，云安全组无需放行 8080。
