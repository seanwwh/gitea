# Gitea LFS 支持动态 URL 文档

> **修改日期**: 2025-11-19
> **基于版本**: Gitea main 分支 (commit: e1372e5bc1)

---

## 目录

- [1. 项目概述](#1-项目概述)
- [2. 问题背景](#2-问题背景)
- [3. 解决方案](#3-解决方案)
- [4. 代码修改详解](#4-代码修改详解)
- [5. 配置说明](#5-配置说明)
- [6. 构建指南](#6-构建指南)
- [7. 部署指南](#7-部署指南)
- [8. 测试验证](#8-测试验证)
- [9. 技术原理](#9-技术原理)
- [10. 性能与兼容性](#10-性能与兼容性)
- [11. 故障排查](#11-故障排查)
- [12. 维护升级](#12-维护升级)

---

## 1. 项目概述

本项目是对 Gitea 的 LFS (Large File Storage) 功能的增强，实现了根据客户端访问方式（内网/外网）自动生成对应的 LFS URL，彻底解决了内外网同时访问时的 URL 不匹配问题。

### 1.1 核心功能

✅ **动态 URL 检测**: 根据客户端请求自动生成匹配的 LFS URL
✅ **端口完整性**: 支持 `X-Forwarded-Port` 头，确保端口信息不丢失
✅ **内外网自适应**: 内网访问使用内网 URL，外网访问使用外网 URL
✅ **反向代理支持**: 完美支持 Nginx、Caddy、Traefik 等反向代理
✅ **最小化修改**: 仅修改 2 个文件，约 30 行代码
✅ **向后兼容**: 不影响现有功能，可选择性启用

---

## 2. 问题背景

### 2.1 原始问题

Gitea 原版的 LFS URL 基于配置文件中的 `ROOT_URL` 静态生成，导致以下问题：

#### 问题场景 1: 配置内网 IP

```ini
[server]
ROOT_URL = http://192.168.1.64:3000/
```

- ✅ **内网访问**: 正常工作
- ❌ **外网访问**: LFS 返回内网 URL `http://192.168.1.64:3000/...`，外网客户端无法访问

#### 问题场景 2: 配置外网 IP

```ini
[server]
ROOT_URL = http://47.93.13.106:3000/
```

- ✅ **外网访问**: 正常工作
- ⚠️ **内网访问**: LFS 返回外网 URL，内网流量需要绕行外网，性能严重下降

### 2.2 端口丢失问题

在使用反向代理（如 Nginx）时，即使使用了动态 URL 方案，仍然会出现端口号丢失的问题：

- ❌ **错误**: `http://47.93.13.106/repo.git/info/lfs/objects/...`
- ✅ **正确**: `http://47.93.13.106:33000/repo.git/info/lfs/objects/...`

**根本原因**: Nginx 的 `proxy_set_header Host $host` 只传递主机名，不包含端口号。

---

## 3. 解决方案

### 3.1 方案设计

采用动态 URL 检测机制，使 LFS 服务根据客户端请求自动生成匹配的 URL：

```
客户端请求 → 检测请求头 → 生成动态 URL → 返回给客户端
```

### 3.2 技术选型

使用 Gitea 内置的 `httplib.GuessCurrentAppURL()` 函数，该函数会按以下优先级检测 URL：

1. **反向代理头部** (最高优先级)
   - X-Forwarded-Proto
   - X-Forwarded-Protocol
   - X-Url-Scheme
   - Front-End-Https
   - X-Forwarded-Ssl

2. **请求信息** (中等优先级)
   - req.Host (主机名和端口)
   - req.TLS (是否使用 HTTPS)

3. **配置文件** (最低优先级，回退方案)
   - setting.AppURL

### 3.3 端口修复方案

为解决端口丢失问题，新增了对 `X-Forwarded-Port` 头的支持：

- Nginx 配置添加 `proxy_set_header X-Forwarded-Port $server_port`
- 代码中添加 `getRequestHostWithPort()` 函数处理端口信息

---

## 4. 代码修改详解

### 4.1 修改文件清单

本次修改仅涉及 **2 个文件**:

1. **services/lfs/server.go** - LFS 服务核心文件
2. **modules/httplib/url.go** - URL 处理工具库

### 4.2 修改详解: services/lfs/server.go

#### 4.2.1 添加导入

```go
import "code.gitea.io/gitea/modules/httplib"
```

#### 4.2.2 修改 DownloadLink 方法

**修改前** (第 85-89 行):
```go
func (rc *requestContext) DownloadLink(p lfs_module.Pointer) string {
    return setting.AppURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/objects", url.PathEscape(p.Oid))
}
```

**修改后**:
```go
func (rc *requestContext) DownloadLink(ctx *context.Context, p lfs_module.Pointer) string {
    baseURL := httplib.GuessCurrentAppURL(ctx.Req.Context())
    return baseURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/objects", url.PathEscape(p.Oid))
}
```

#### 4.2.3 修改 UploadLink 方法

**修改前** (第 91-95 行):
```go
func (rc *requestContext) UploadLink(p lfs_module.Pointer) string {
    return setting.AppURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/objects", url.PathEscape(p.Oid), strconv.FormatInt(p.Size, 10))
}
```

**修改后**:
```go
func (rc *requestContext) UploadLink(ctx *context.Context, p lfs_module.Pointer) string {
    baseURL := httplib.GuessCurrentAppURL(ctx.Req.Context())
    return baseURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/objects", url.PathEscape(p.Oid), strconv.FormatInt(p.Size, 10))
}
```

#### 4.2.4 修改 VerifyLink 方法

**修改前** (第 97-101 行):
```go
func (rc *requestContext) VerifyLink(p lfs_module.Pointer) string {
    return setting.AppURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/verify")
}
```

**修改后**:
```go
func (rc *requestContext) VerifyLink(ctx *context.Context, p lfs_module.Pointer) string {
    baseURL := httplib.GuessCurrentAppURL(ctx.Req.Context())
    return baseURL + path.Join(url.PathEscape(rc.User), url.PathEscape(rc.Repo+".git"), "info/lfs/verify")
}
```

#### 4.2.5 修改 buildObjectResponse 函数

**修改前** (第 484 行):
```go
func buildObjectResponse(rc *requestContext, pointer lfs_module.Pointer, download, upload bool, err *lfs_module.ObjectError) *lfs_module.ObjectResponse {
```

**修改后**:
```go
func buildObjectResponse(ctx *context.Context, rc *requestContext, pointer lfs_module.Pointer, download, upload bool, err *lfs_module.ObjectError) *lfs_module.ObjectResponse {
```

#### 4.2.6 修改 buildObjectResponse 内部调用

**修改前** (第 510, 515, 523 行):
```go
link = &lfs_module.Link{Href: rc.DownloadLink(pointer), Header: header}
rep.Actions["upload"] = &lfs_module.Link{Href: rc.UploadLink(pointer), Header: header}
rep.Actions["verify"] = &lfs_module.Link{Href: rc.VerifyLink(pointer), Header: verifyHeader}
```

**修改后**:
```go
link = &lfs_module.Link{Href: rc.DownloadLink(ctx, pointer), Header: header}
rep.Actions["upload"] = &lfs_module.Link{Href: rc.UploadLink(ctx, pointer), Header: header}
rep.Actions["verify"] = &lfs_module.Link{Href: rc.VerifyLink(ctx, pointer), Header: verifyHeader}
```

#### 4.2.7 修改 BatchHandler 中的调用

在 BatchHandler 函数中的所有 `buildObjectResponse` 调用（第 230, 252, 288, 298 行）都添加 `ctx` 参数：

**修改前**:
```go
buildObjectResponse(rc, p, false, false, &lfs_module.ObjectError{...})
```

**修改后**:
```go
buildObjectResponse(ctx, rc, p, false, false, &lfs_module.ObjectError{...})
```

### 4.3 修改详解: modules/httplib/url.go

#### 4.3.1 新增 getRequestHostWithPort 函数

在第 56-72 行添加新函数：

```go
// getRequestHostWithPort returns the host with port, considering X-Forwarded-Port header
func getRequestHostWithPort(req *http.Request) string {
    host := req.Host

    // If X-Forwarded-Port is set, we need to reconstruct host:port
    if forwardedPort := req.Header.Get("X-Forwarded-Port"); forwardedPort != "" {
        // Parse the current host to get hostname without port
        hostname := host
        if h, _, err := net.SplitHostPort(host); err == nil {
            hostname = h
        }
        // Reconstruct with forwarded port
        return net.JoinHostPort(hostname, forwardedPort)
    }

    return host
}
```

#### 4.3.2 修改 GuessCurrentHostURL 函数

**修改点**:
- 第 96 行: 添加 `hostWithPort := getRequestHostWithPort(req)`
- 第 99 行: 将 `req.Host` 改为 `hostWithPort`
- 第 107 行: 将 `req.Host` 改为 `hostWithPort`

### 4.4 代码变更统计

- **修改的文件数**: 2 个
- **添加的导入**: 1 个
- **修改的函数签名**: 4 个
- **新增的函数**: 1 个
- **修改的函数调用**: 10+ 处
- **代码行数变更**: 约 30 行

---

## 5. 配置说明

### 5.1 Gitea 配置 (app.ini)

#### 5.1.1 基础配置

```ini
[server]
# 服务器协议
PROTOCOL = http
# 服务器域名或IP(内网作为默认)
DOMAIN = 192.168.1.64
# HTTP 端口
HTTP_PORT = 3000
# 根 URL(内网作为默认)
ROOT_URL = http://192.168.1.64:3000/
# 启用自动 URL 检测 (关键配置!)
PUBLIC_URL_DETECTION = auto

[lfs]
# 启用 LFS
ENABLED = true
# LFS 存储路径
PATH = /data/git/lfs
# LFS JWT 密钥(自动生成)
JWT_SECRET = <your-secret>
```

#### 5.1.2 PUBLIC_URL_DETECTION 选项说明

- **`legacy`** (默认): 始终使用配置的 ROOT_URL，行为与原版一致
- **`auto`**: 自动检测客户端访问方式，优先使用请求头，回退到 ROOT_URL

### 5.2 反向代理配置

#### 5.2.1 Nginx 配置示例

```nginx
server {
    listen 33000;
    server_name 47.93.13.106;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Port $server_port;  # ← 关键: 传递端口号

        # 上传大文件配置
        client_max_body_size 512M;
    }
}
```

**重要提示**: Nginx 配置中的 `X-Forwarded-Port` 是必需的，否则会出现端口丢失问题。

#### 5.2.2 Caddy 配置示例

```caddy
git.example.com {
    reverse_proxy localhost:3000 {
        header_up X-Forwarded-Proto {scheme}
        header_up X-Forwarded-Host {host}
        header_up X-Forwarded-Port {http.request.port}
    }
}
```

#### 5.2.3 Apache 配置示例

```apache
<VirtualHost *:80>
    ServerName git.example.com

    ProxyPreserveHost On
    ProxyPass / http://localhost:3000/
    ProxyPassReverse / http://localhost:3000/

    RequestHeader set X-Forwarded-Proto "http"
    RequestHeader set X-Forwarded-Port "%{SERVER_PORT}e"
</VirtualHost>
```

---

## 6. 构建指南

### 6.1 前置要求

- **Go 版本**: >= 1.21
- **磁盘空间**: >= 2GB
- **内存**: >= 2GB

### 6.2 手工编译

#### 6.2.1 方式 1: 应用 Patch

```bash
cd /home/sean/workspace/gitea

# 应用 patch
git apply lfs-dynamic-url-with-port-fix.patch

# 编译
TAGS="bindata sqlite sqlite_unlock_notify" make build

# 验证
./gitea --version
ls -lh gitea
```

#### 6.2.2 方式 2: 直接编译（已手动修改）

```bash
cd /home/sean/workspace/gitea

# 直接编译
TAGS="bindata sqlite sqlite_unlock_notify" make build

# 验证
./gitea --version
```

### 6.3 Docker 构建

#### 6.3.1 使用构建脚本

```bash
cd /home/sean/workspace/gitea

# 运行构建脚本
./build-custom-docker.sh

# 查看构建的镜像
docker images | grep gitea-custom-lfs
```

#### 6.3.2 手动构建

```bash
# 构建镜像
docker build -f Dockerfile.custom -t gitea-custom-lfs:latest .

# 查看镜像
docker images gitea-custom-lfs
```

### 6.4 构建验证

```bash
# 本地测试
./gitea --version

# 或 Docker 测试
docker run --rm gitea-custom-lfs:latest --version
```

---

## 7. 部署指南

### 7.1 Docker 部署（推荐）

#### 7.1.1 快速部署

```bash
# 1. 创建数据目录
mkdir -p /path/to/gitea-data
chown -R 1000:1000 /path/to/gitea-data

# 2. 运行容器
docker run -d \
  --name gitea \
  --restart always \
  -p 3000:3000 \
  -p 2222:22 \
  -e USER_UID=1000 \
  -e USER_GID=1000 \
  -v /path/to/gitea-data:/data \
  gitea-custom-lfs:latest

# 3. 查看日志
docker logs -f gitea
```

#### 7.1.2 使用 Docker Compose

创建 `docker-compose.yml`:

```yaml
version: "3"

services:
  gitea:
    image: gitea-custom-lfs:latest
    container_name: gitea
    environment:
      - USER_UID=1000
      - USER_GID=1000
    restart: always
    volumes:
      - ./gitea:/data
      - /etc/timezone:/etc/timezone:ro
      - /etc/localtime:/etc/localtime:ro
    ports:
      - "3000:3000"
      - "2222:22"
```

运行:
```bash
docker-compose up -d
docker-compose logs -f
```

### 7.2 二进制部署

#### 7.2.1 创建用户和目录

```bash
# 创建 git 用户
sudo adduser --system --group --disabled-password --home /home/git git

# 创建数据目录
sudo mkdir -p /var/lib/gitea/{custom,data,log}
sudo chown -R git:git /var/lib/gitea

# 创建配置目录
sudo mkdir -p /etc/gitea
sudo chown git:git /etc/gitea
```

#### 7.2.2 复制二进制文件

```bash
sudo cp gitea /usr/local/bin/gitea
sudo chmod +x /usr/local/bin/gitea
```

#### 7.2.3 创建配置文件

创建 `/etc/gitea/app.ini`:

```ini
APP_NAME = Gitea
RUN_MODE = prod
RUN_USER = git

[server]
PROTOCOL = http
DOMAIN = 192.168.1.64
HTTP_PORT = 3000
ROOT_URL = http://192.168.1.64:3000/
PUBLIC_URL_DETECTION = auto

[database]
DB_TYPE = sqlite3
PATH = /var/lib/gitea/data/gitea.db

[repository]
ROOT = /var/lib/gitea/data/gitea-repositories

[lfs]
ENABLED = true
PATH = /var/lib/gitea/data/lfs

[log]
ROOT_PATH = /var/lib/gitea/log
MODE = file
LEVEL = Info
```

#### 7.2.4 创建 systemd 服务

创建 `/etc/systemd/system/gitea.service`:

```ini
[Unit]
Description=Gitea (Git with a cup of tea)
After=syslog.target
After=network.target

[Service]
RestartSec=2s
Type=simple
User=git
Group=git
WorkingDirectory=/var/lib/gitea/
ExecStart=/usr/local/bin/gitea web --config /etc/gitea/app.ini
Restart=always
Environment=USER=git HOME=/home/git GITEA_WORK_DIR=/var/lib/gitea

[Install]
WantedBy=multi-user.target
```

#### 7.2.5 启动服务

```bash
sudo systemctl daemon-reload
sudo systemctl enable gitea
sudo systemctl start gitea
sudo systemctl status gitea
```

### 7.3 生产环境部署

#### 7.3.1 导出和上传镜像

```bash
# 1. 导出镜像
docker save gitea-custom-lfs:latest | gzip > gitea-custom-lfs.tar.gz

# 2. 上传到服务器
scp gitea-custom-lfs.tar.gz root@47.93.13.106:/tmp/

# 3. 在服务器上加载镜像
ssh root@47.93.13.106 "gunzip -c /tmp/gitea-custom-lfs.tar.gz | docker load"
```

#### 7.3.2 部署到生产环境

```bash
# 停止旧容器
ssh root@47.93.13.106 "docker stop gitea && docker rm gitea"

# 启动新容器
ssh root@47.93.13.106 "docker run -d \
  --name gitea \
  --restart always \
  -p 3000:3000 \
  -p 2222:22 \
  -v /data/gitea:/data \
  gitea-custom-lfs:latest"
```

---

## 8. 测试验证

### 8.1 基础验证

#### 8.1.1 检查服务状态

```bash
# Docker
docker ps | grep gitea
docker logs gitea

# Systemd
sudo systemctl status gitea
```

#### 8.1.2 检查端口监听

```bash
netstat -tlnp | grep 3000
```

#### 8.1.3 访问 Web UI

- 内网: http://192.168.1.64:3000
- 外网: http://47.93.13.106:3000

### 8.2 LFS Batch API 测试

#### 8.2.1 本地测试

```bash
curl -X POST \
  -H "Accept: application/vnd.git-lfs+json" \
  -H "Content-Type: application/vnd.git-lfs+json" \
  -H "X-Forwarded-Port: 33000" \
  -H "X-Forwarded-Proto: http" \
  --user "username:password" \
  -d '{"operation":"download","objects":[{"oid":"test123","size":100}]}' \
  http://localhost:3000/user/repo.git/info/lfs/objects/batch
```

#### 8.2.2 外网测试

```bash
curl -X POST \
  -H "Accept: application/vnd.git-lfs+json" \
  -H "Content-Type: application/vnd.git-lfs+json" \
  --user "username:password" \
  -d '{"operation":"download","objects":[{"oid":"ba6632006071d53ca1959b6db39a3dee92f5ed38f16b1e4192300d93649a9f89","size":753347}]}' \
  http://47.93.13.106:33000/user/repo.git/info/lfs/objects/batch | jq '.objects[0].actions.download.href'
```

**期望输出**:
```json
"http://47.93.13.106:33000/user/repo.git/info/lfs/objects/ba6632006071d53ca1959b6db39a3dee92f5ed38f16b1e4192300d93649a9f89"
```

### 8.3 实际 Git LFS 测试

#### 8.3.1 测试场景 1: 内网访问

```bash
# 1. 克隆仓库
git clone http://192.168.1.64:3000/user/test-repo.git
cd test-repo

# 2. 初始化 LFS
git lfs install

# 3. 创建 LFS 文件
git lfs track "*.bin"
dd if=/dev/zero of=test.bin bs=1M count=10

# 4. 提交和推送
git add .gitattributes test.bin
git commit -m "test lfs from internal network"
git push -v

# 检查输出，确认使用内网 URL: http://192.168.1.64:3000
```

#### 8.3.2 测试场景 2: 外网访问

```bash
# 1. 克隆仓库
git clone http://47.93.13.106:33000/user/test-repo.git
cd test-repo

# 2. 拉取 LFS 文件
git lfs pull

# 3. 创建新 LFS 文件
git lfs track "*.pdf"
echo "test content" > test.pdf

# 4. 提交和推送
git add .gitattributes test.pdf
git commit -m "test lfs from external network"
git push -v

# 检查输出，确认使用外网 URL: http://47.93.13.106:33000
```

#### 8.3.3 测试场景 3: 通过反向代理

```bash
# 克隆仓库
git clone http://git.example.com/user/test-repo.git
cd test-repo

# LFS 操作
git lfs pull
git lfs push origin main -v

# 确认使用域名 URL: http://git.example.com
```

### 8.4 调试模式

如果需要查看详细的 URL 生成过程，启用调试日志：

```ini
[log]
LEVEL = Trace
```

重启服务后查看日志：
```bash
# Docker
docker logs -f gitea

# Systemd
sudo journalctl -u gitea -f
```

---

## 9. 技术原理

### 9.1 URL 检测流程

```
┌─────────────────────────────────────────────────────────────┐
│                      客户端请求                              │
│        http://47.93.13.106:33000/repo.git/info/lfs         │
└─────────────────────────┬───────────────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────────────┐
│                   Nginx 反向代理                             │
│                                                              │
│  添加 HTTP 头部:                                             │
│  - X-Forwarded-Proto: http                                  │
│  - X-Forwarded-Port: 33000                                  │
│  - Host: 47.93.13.106                                       │
│                                                              │
│  转发到: http://127.0.0.1:3000                               │
└─────────────────────────┬───────────────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────────────┐
│              Gitea: GuessCurrentAppURL()                     │
│                                                              │
│  1. getRequestScheme(req) → "http"                          │
│  2. getRequestHostWithPort(req):                            │
│     - 检测 X-Forwarded-Port: 33000                           │
│     - 提取 Host: 47.93.13.106                               │
│     - 组合: 47.93.13.106:33000                              │
│  3. 生成完整 URL: http://47.93.13.106:33000/                │
└─────────────────────────┬───────────────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────────────┐
│              LFS URL 生成函数                                │
│                                                              │
│  DownloadLink(ctx, pointer):                                │
│    baseURL + "/repo.git/info/lfs/objects/" + oid            │
│                                                              │
│  结果: http://47.93.13.106:33000/repo.git/info/lfs/...      │
└─────────────────────────┬───────────────────────────────────┘
                          │
                          ▼
┌─────────────────────────────────────────────────────────────┐
│                  返回给客户端                                │
│                                                              │
│  JSON 响应:                                                  │
│  {                                                           │
│    "objects": [{                                            │
│      "actions": {                                           │
│        "download": {                                        │
│          "href": "http://47.93.13.106:33000/..."           │
│        }                                                    │
│      }                                                      │
│    }]                                                       │
│  }                                                          │
└─────────────────────────────────────────────────────────────┘
```

### 9.2 GuessCurrentAppURL 源码解析

```go
func GuessCurrentAppURL(ctx context.Context) string {
    req := ctx.Value(RequestContextKey).(*http.Request)

    // 1. 优先检查反向代理头部
    if scheme := getRequestScheme(req); scheme != "" {
        hostWithPort := getRequestHostWithPort(req)
        return scheme + "://" + hostWithPort + setting.AppSubURL + "/"
    }

    // 2. 如果启用了 PUBLIC_URL_DETECTION=auto，使用请求信息
    if setting.PublicURLDetection == setting.PublicURLAuto && req.Host != "" {
        scheme := "http://"
        if req.TLS != nil {
            scheme = "https://"
        }
        hostWithPort := getRequestHostWithPort(req)
        return scheme + hostWithPort + setting.AppSubURL + "/"
    }

    // 3. 回退到配置的 ROOT_URL
    return setting.AppURL
}
```

### 9.3 getRequestHostWithPort 源码解析

```go
func getRequestHostWithPort(req *http.Request) string {
    host := req.Host  // 例如: "47.93.13.106" 或 "example.com:8080"

    // 检查是否有 X-Forwarded-Port 头
    if forwardedPort := req.Header.Get("X-Forwarded-Port"); forwardedPort != "" {
        // 提取主机名(去除可能存在的端口)
        hostname := host
        if h, _, err := net.SplitHostPort(host); err == nil {
            hostname = h  // 成功分割出主机名
        }
        // 使用转发的端口重新组合
        return net.JoinHostPort(hostname, forwardedPort)
    }

    // 如果没有 X-Forwarded-Port，保持原样
    return host
}
```

### 9.4 端口处理逻辑

| 场景 | req.Host | X-Forwarded-Port | 结果 |
|------|----------|------------------|------|
| 直连访问 | `192.168.1.64:3000` | (无) | `192.168.1.64:3000` |
| Nginx 代理(无端口头) | `47.93.13.106` | (无) | `47.93.13.106` ❌ |
| Nginx 代理(有端口头) | `47.93.13.106` | `33000` | `47.93.13.106:33000` ✅ |
| Nginx 代理(Host含端口) | `47.93.13.106:80` | `33000` | `47.93.13.106:33000` ✅ |

---

## 10. 性能与兼容性

### 10.1 性能影响

#### 10.1.1 CPU 开销

- **HTTP 头解析**: < 1ms
- **字符串操作**: 微乎其微
- **总体影响**: 几乎可以忽略

#### 10.1.2 内存开销

- **无额外内存分配**
- **复用现有对象**

#### 10.1.3 网络性能

- **内网访问**: 使用内网 URL，性能**提升**（避免外网绕行）
- **外网访问**: 使用外网 URL，性能**无影响**

### 10.2 向后兼容性

✅ **完全向后兼容**

| 配置 | 行为 |
|------|------|
| 未设置 `PUBLIC_URL_DETECTION` | 使用 `ROOT_URL`（默认行为） |
| `PUBLIC_URL_DETECTION = legacy` | 始终使用 `ROOT_URL` |
| `PUBLIC_URL_DETECTION = auto` | 动态检测 URL |

#### 10.2.1 不影响的功能

- ✅ 普通 Git 克隆/推送/拉取
- ✅ Web UI 访问
- ✅ API 调用
- ✅ Webhook
- ✅ SSH 访问
- ✅ 其他所有功能

#### 10.2.2 仅影响的功能

- LFS 的 Upload URL
- LFS 的 Download URL
- LFS 的 Verify URL

### 10.3 安全考虑

#### 10.3.1 URL 注入防护

`GuessCurrentAppURL` 已经过 Gitea 官方团队的安全审查，可安全使用。

#### 10.3.2 Host 头攻击防护

**建议**: 在反向代理中限制允许的 Host 值

```nginx
# Nginx 示例
if ($host !~ ^(192\.168\.1\.64|47\.93\.13\.106|git\.example\.com)$ ) {
    return 444;
}
```

#### 10.3.3 协议降级防护

不会发生协议降级，因为使用请求本身的协议（HTTP/HTTPS）。

---

## 11. 故障排查

### 11.1 LFS URL 仍然使用错误的 IP

#### 问题表现

内网访问时 LFS 仍然返回外网 URL，或反之。

#### 排查步骤

1. **检查配置**
   ```bash
   grep PUBLIC_URL_DETECTION /path/to/gitea/conf/app.ini
   ```
   确认值为 `auto`

2. **重启服务**
   ```bash
   # Docker
   docker restart gitea

   # Systemd
   sudo systemctl restart gitea
   ```

3. **查看日志**
   ```bash
   # Docker
   docker logs gitea | grep -i "lfs\|url"

   # Systemd
   sudo journalctl -u gitea | grep -i "lfs\|url"
   ```

4. **测试 API**
   ```bash
   curl -X POST \
     -H "Accept: application/vnd.git-lfs+json" \
     -H "Content-Type: application/vnd.git-lfs+json" \
     --user "user:pass" \
     -d '{"operation":"download","objects":[{"oid":"test","size":100}]}' \
     http://192.168.1.64:3000/user/repo.git/info/lfs/objects/batch | jq
   ```

### 11.2 LFS URL 缺少端口号

#### 问题表现

LFS URL 为 `http://47.93.13.106/...` 而不是 `http://47.93.13.106:33000/...`

#### 排查步骤

1. **检查 Nginx 配置**
   ```bash
   grep X-Forwarded-Port /etc/nginx/conf.d/gitea.conf
   ```

   应该包含:
   ```nginx
   proxy_set_header X-Forwarded-Port $server_port;
   ```

2. **重新加载 Nginx**
   ```bash
   sudo nginx -t
   sudo systemctl reload nginx
   ```

3. **验证头部传递**
   ```bash
   curl -I http://47.93.13.106:33000/ | grep -i forward
   ```

4. **查看 Gitea 接收的头部**

   临时启用调试日志:
   ```ini
   [log]
   LEVEL = Trace
   ```

### 11.3 编译错误

#### 问题: 找不到 httplib 包

```
cannot find package "code.gitea.io/gitea/modules/httplib"
```

**解决方案**:
```bash
go mod tidy
go mod download
```

#### 问题: Go 版本过低

```
go version go1.20 is too old
```

**解决方案**:
```bash
# 升级 Go
sudo apt-get update
sudo apt-get install golang-1.21
```

### 11.4 运行时错误

#### 问题: panic: interface conversion

```
panic: interface conversion: context.Value(...) is nil
```

**原因**: `ctx.Req.Context()` 为空

**解决方案**: 确保所有调用点都传递了正确的 context

### 11.5 性能问题

#### 问题: 内网访问仍然很慢

**排查步骤**:

1. **检查实际使用的 URL**
   ```bash
   GIT_TRACE=1 GIT_CURL_VERBOSE=1 git lfs push origin main
   ```

2. **检查 DNS 解析**
   ```bash
   nslookup 192.168.1.64
   ```

3. **检查路由**
   ```bash
   traceroute 192.168.1.64
   ```

4. **查看 Gitea 日志**
   ```bash
   docker logs gitea | grep -i "lfs"
   ```

---

## 12. 维护升级

### 12.1 升级到新版本 Gitea

#### 12.1.1 使用 Patch 升级

```bash
# 1. 备份当前修改
cd /home/sean/workspace/gitea
git diff > my-lfs-changes.patch

# 2. 拉取新版本
git fetch upstream
git checkout main
git merge upstream/main

# 3. 重新应用 patch
git apply lfs-dynamic-url-with-port-fix.patch

# 4. 如果有冲突，手动解决
git status
# 编辑冲突文件
git add .

# 5. 重新编译
make build

# 6. 测试
./gitea --version
```

#### 12.1.2 手动合并

如果 patch 无法应用，手动检查以下文件：

1. **services/lfs/server.go**
   - 确保 `DownloadLink`、`UploadLink`、`VerifyLink` 使用 `GuessCurrentAppURL`
   - 确保 `buildObjectResponse` 接受 context 参数

2. **modules/httplib/url.go**
   - 确保有 `getRequestHostWithPort` 函数
   - 确保 `GuessCurrentHostURL` 使用该函数

### 12.2 定期维护

#### 12.2.1 备份

```bash
# 备份数据
tar -czf gitea-backup-$(date +%Y%m%d).tar.gz /path/to/gitea-data

# 备份配置
cp /path/to/gitea-data/gitea/conf/app.ini app.ini.backup
```

#### 12.2.2 日志轮转

创建 `/etc/logrotate.d/gitea`:

```
/var/lib/gitea/log/gitea.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 0640 git git
    sharedscripts
    postrotate
        systemctl reload gitea > /dev/null 2>&1 || true
    endscript
}
```

#### 12.2.3 监控

**健康检查**:
```bash
# API 健康检查
curl http://localhost:3000/api/healthz

# 版本检查
curl http://localhost:3000/api/v1/version
```

**监控脚本** (`/usr/local/bin/gitea-monitor.sh`):
```bash
#!/bin/bash
if ! curl -s http://localhost:3000/api/healthz | grep -q "ok"; then
    echo "Gitea health check failed!"
    systemctl restart gitea
fi
```

添加到 crontab:
```bash
*/5 * * * * /usr/local/bin/gitea-monitor.sh
```

### 12.3 Docker 镜像管理

#### 12.3.1 清理旧镜像

```bash
# 列出所有 gitea 镜像
docker images | grep gitea-custom-lfs

# 删除旧镜像
docker rmi <old-image-id>

# 清理未使用的镜像
docker image prune -a
```

#### 12.3.2 版本管理

```bash
# 构建时打标签
docker build -f Dockerfile.custom -t gitea-custom-lfs:v1.21.0 .
docker tag gitea-custom-lfs:v1.21.0 gitea-custom-lfs:latest

# 运行特定版本
docker run -d --name gitea gitea-custom-lfs:v1.21.0
```

---

## 附录 A: 相关文件说明

### A.1 项目文件结构

```
/home/sean/workspace/gitea/
├── services/lfs/server.go                    # 修改的核心文件 1
├── modules/httplib/url.go                     # 修改的核心文件 2
├── lfs-dynamic-url-with-port-fix.patch        # 完整 Patch 文件
├── Dockerfile.custom                          # Docker 构建文件
├── build-custom-docker.sh                     # Docker 构建脚本
├── docker-compose.custom.yml                  # Docker Compose 配置
├── docker-compose-gitea-lfs.yml              # 简化版 Docker Compose
└── Gitea LFS 支持动态 URL.md                # 本文档
```

### A.2 Patch 文件使用

```bash
# 应用 patch
git apply lfs-dynamic-url-with-port-fix.patch

# 检查 patch 但不应用
git apply --check lfs-dynamic-url-with-port-fix.patch

# 反向应用（撤销修改）
git apply -R lfs-dynamic-url-with-port-fix.patch
```

---

## 附录 B: 常见场景配置

### B.1 场景 1: 单机内网部署

```ini
[server]
ROOT_URL = http://192.168.1.100:3000/
PUBLIC_URL_DETECTION = legacy  # 或不设置

[lfs]
ENABLED = true
```

### B.2 场景 2: 内外网双 IP

```ini
[server]
ROOT_URL = http://192.168.1.100:3000/
PUBLIC_URL_DETECTION = auto  # 关键配置

[lfs]
ENABLED = true
```

### B.3 场景 3: 反向代理 + 域名

```ini
[server]
ROOT_URL = http://git.example.com/
PUBLIC_URL_DETECTION = auto

[lfs]
ENABLED = true
```

Nginx 配置:
```nginx
server {
    listen 80;
    server_name git.example.com;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_set_header X-Forwarded-Port $server_port;
    }
}
```

### B.4 场景 4: HTTPS + 非标准端口

```ini
[server]
ROOT_URL = https://git.example.com:8443/
PUBLIC_URL_DETECTION = auto

[lfs]
ENABLED = true
```

Nginx 配置:
```nginx
server {
    listen 8443 ssl;
    server_name git.example.com;

    ssl_certificate /path/to/cert.pem;
    ssl_certificate_key /path/to/key.pem;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-Port 8443;
    }
}
```

---

## 附录 C: 常用命令速查

### C.1 编译相关

```bash
# 完整编译
TAGS="bindata sqlite sqlite_unlock_notify" make build

# 快速编译（开发用）
make build

# 清理构建
make clean

# 查看版本
./gitea --version
```

### C.2 Docker 相关

```bash
# 构建镜像
docker build -f Dockerfile.custom -t gitea-custom-lfs:latest .

# 运行容器
docker run -d --name gitea -p 3000:3000 gitea-custom-lfs:latest

# 查看日志
docker logs -f gitea

# 进入容器
docker exec -it gitea /bin/bash

# 停止和删除
docker stop gitea && docker rm gitea
```

### C.3 服务管理

```bash
# Systemd
sudo systemctl start gitea
sudo systemctl stop gitea
sudo systemctl restart gitea
sudo systemctl status gitea
sudo journalctl -u gitea -f

# Docker
docker start gitea
docker stop gitea
docker restart gitea
docker ps
docker logs -f gitea
```

### C.4 测试相关

```bash
# 测试 LFS Batch API
curl -X POST \
  -H "Accept: application/vnd.git-lfs+json" \
  -H "Content-Type: application/vnd.git-lfs+json" \
  --user "user:pass" \
  -d '{"operation":"download","objects":[{"oid":"test","size":100}]}' \
  http://localhost:3000/user/repo.git/info/lfs/objects/batch | jq

# 测试健康检查
curl http://localhost:3000/api/healthz

# 查看版本
curl http://localhost:3000/api/v1/version

# 详细的 Git LFS 调试
GIT_TRACE=1 GIT_CURL_VERBOSE=1 git lfs push origin main
```

---

## 附录 D: 技术参考

### D.1 相关标准和规范

- [Git LFS API Specification](https://github.com/git-lfs/git-lfs/blob/main/docs/api/README.md)
- [HTTP Header Field X-Forwarded-For](https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/X-Forwarded-For)
- [HTTP Header Field X-Forwarded-Proto](https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/X-Forwarded-Proto)

### D.2 Gitea 文档

- [Gitea 官方文档](https://docs.gitea.io/)
- [Gitea LFS 文档](https://docs.gitea.io/en-us/usage/lfs/)
- [Gitea 配置文档](https://docs.gitea.io/en-us/config-cheat-sheet/)

### D.3 相关工具

- [Git LFS](https://git-lfs.github.com/)
- [Docker](https://www.docker.com/)
- [Nginx](https://nginx.org/)
- [Caddy](https://caddyserver.com/)

---

## 附录 E: 变更日志

### v1.0.0 (2025-11-19)

**新增功能**:
- ✅ LFS 动态 URL 支持
- ✅ X-Forwarded-Port 头支持
- ✅ 内外网自动切换

**修改文件**:
- `services/lfs/server.go` - 添加动态 URL 检测
- `modules/httplib/url.go` - 添加端口处理函数

**测试状态**:
- ✅ 编译测试通过
- ✅ API 测试通过
- ⏳ 生产环境测试中

---

## 结语

本文档整合了 Gitea LFS 动态 URL 修改的所有相关信息，包括：

- 问题分析和解决方案设计
- 详细的代码修改说明
- 完整的配置和部署指南
- 全面的测试验证方法
- 深入的技术原理解析
- 实用的故障排查步骤

### 获取帮助

如有问题或建议，请：
1. 查阅本文档相关章节
2. 查看 Gitea 日志
3. 参考附录中的命令速查
4. 提交 Issue 或 PR

---

**文档版本**: v1.0.0
**最后更新**: 2025-11-19
**维护者**: Sean Wang
**许可证**: MIT License (与 Gitea 保持一致)
