# 云端部署

当前可单独启动网页容器。它提供豆瓣查询入口和启动检查。Z-Library、微信读书与 Dropbox 服务尚未接入。现有 Mac 桌面版可继续独立使用。

在已安装 Docker Compose 的 Ubuntu 服务器上，从仓库根目录执行：

```sh
sh cloud/start-web.sh
curl -fsS http://127.0.0.1:8080/health
```

预期输出 `ok`。脚本使用 Ubuntu 软件源中的 `busybox-static` 在服务器本机构建网页镜像，不访问 Docker Hub。如果找不到 Ubuntu 软件包，请先运行 `apt update`。网页端口只绑定服务器回环地址，云安全组无需放行 8080。
