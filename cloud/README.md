# 云端部署

四个 Docker Compose 服务分别负责网页、Z-Library 搜索和下载、微信读书导入、Dropbox 上传。网页仅绑定服务器的 `127.0.0.1:8080`，其他服务只在 Docker 网络内提供接口。请仅下载和传输你有权使用的电子书。

## 1. 更新并启动四个容器

在已安装 Docker 和 Docker Compose 的 Ubuntu 服务器上，进入仓库的 `cloud` 目录，逐行运行：

```sh
git pull --ff-only
sh deploy.sh
```

构建失败时最多重试两次。四个服务都显示 `OK` 且最后输出 `ok` 表示服务已启动，账号授权仍需单独完成。脚本从 Ubuntu 和 zlib 官方发布地址下载并校验文件，使用 Ubuntu 软件源安装运行依赖，不访问 Docker Hub。

## 2. 逐个启动与授权

先启动 Z-Library 并检测可用域名。把登录命令里的示例地址换成检测通过的地址。

```sh
docker compose up -d zlibrary
docker compose exec zlibrary zlib doctor
docker compose exec zlibrary zlib login --domain https://your-domain.example
```

再启动微信读书，按终端提示扫码确认：

```sh
docker compose up -d weread
docker compose exec weread zlib weread login
```

最后启动 Dropbox 并配置 OAuth：

```sh
docker compose up -d dropbox
docker compose exec dropbox rclone --config /config/rclone.conf config
```

在 rclone 中新建 remote，名称填 `dropbox`，类型也选 `dropbox`。服务器没有浏览器，自动打开浏览器的提示选 **No**，然后在带浏览器的电脑上执行 rclone 提示的授权命令。授权结果只贴回服务器的 rclone 配置窗口。[rclone 无浏览器授权说明](https://rclone.org/remote_setup/)

完成后运行 `docker compose ps` 查看四个容器。登录信息保存在各自的 Docker 卷。升级时保留卷。下载文件保存在服务器的 `books` 卷，Dropbox 副本位于「电子书」下的任务目录。

## 3. 从 Mac 访问

在华为云安全组给 Mac 当前公网 IP 开放 TCP 22。在 Mac 本机终端保持下面的 SSH 会话运行，将占位符换成服务器公网 IP：

```sh
ssh -o ExitOnForwardFailure=yes -N -L 8080:127.0.0.1:8080 root@服务器公网IP
```

然后打开 [找书助手](http://127.0.0.1:8080/)。如果服务器端健康检查成功、Mac 页面仍显示连接拒绝，先确认 SSH 会话有没有报错或退出。公网无需开放 8080。

在网页搜书、选版本，点「下载并推送」。下载完成后，微信读书和 Dropbox 分别返回操作结果。若微信读书推送结果不明确，先查看书架，再决定是否重试。共享终端截图前请遮住二维码和令牌。
