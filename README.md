# lula_admin

基于 lula 框架的后台管理服务端。后端源码位于 `lula/`（`lualib/admin`、`scripts/admin`），运行时由 lula 骨架 + admin 业务文件 + 前端静态资源组成。完整说明见 [`lula/README.md`](lula/README.md)。

## 目录结构

```
.
├── lula/                           # 后端源码（唯一源码位置）
│   ├── lualib/admin/               # 业务模块（core / repo / auth / menu / http）
│   ├── scripts/admin/              # 跨平台 CLI（cli.lua + cli/）与兼容入口 httpd.lua
│   ├── config/admin.example.json   # 运行配置示例
│   ├── sql/admin.sql               # MySQL 表结构与种子数据（同步到 runtime/sql/）
│   ├── ecosystem.config.js         # PM2 配置（同步到 runtime 根，按 runtime 解析路径）
│   └── tests/                      # 回归测试（无需 MySQL）
├── admin/ component/ view/ config/ # 前端静态资源
├── index.html login.html init.html # 前端入口页面
└── tools/                          # 发布期前端 JS 压缩（可选）
```

## 环境要求

- lula 骨架：新版 `lula`（Windows 为 `lula.exe`）+ 同目录平台动态库 + 框架 `lualib/`、`scripts/`；宿主需支持 `...` 参数透传
- MySQL 5.7+ / 8.0
- 可选：Node.js（仅发布期 JS 压缩）

## 快速开始

`<runtime>` 指任意路径的 lula 骨架目录（不要求命名为 `app/`），`<repo>` 指本仓库根目录。lula 宿主默认 `package.path` 相对 cwd，以下命令均在 `<runtime>` 目录内执行：

```bash
cd <runtime>

# 1. 安装 admin 业务文件、配置示例、SQL 脚本、测试、PM2 配置与前端静态资源
./lula scripts/admin/cli.lua init --runtime . --src <repo>/lula --web <repo>

# 2. 复制 config/admin.example.json 为 config/admin.json，填写 db 与 init_token

# 3. 导入数据库（建库、建表与种子数据；使用 config/admin.json 的 db 配置）
./lula scripts/admin/cli.lua sql

# 4. 检查并启动
./lula scripts/admin/cli.lua doctor
./lula scripts/admin/cli.lua run
```

Windows 使用 `lula.exe`：

```bat
cd /d C:\srv\lula-admin
lula.exe scripts\admin\cli.lua init --runtime . --src C:\work\<repo>\lula --web C:\work\<repo>
lula.exe scripts\admin\cli.lua run
```

启动后访问 `http://<host>:<port>/init.html`，填写 `init_token` 创建首个管理员；初始化完成后通过 `/login.html` 登录。`init` 不会创建或覆盖 `config/admin.json`，重复执行幂等。

## 配置

默认配置文件为 `config/admin.json`（可用 `LULA_ADMIN_CONFIG` 指定路径），优先级：环境变量 > 配置文件 > 默认值。

| 字段 | 说明 |
| --- | --- |
| `http.host` / `http.port` | 监听地址与端口（默认 `127.0.0.1:8080`） |
| `http.timing` / `http.timing_origins` | 开启 Server-Timing 接口分段计时（默认关闭）及跨源读取白名单（默认空 = 仅同源） |
| `web_root` | 前端静态资源目录（默认 `./web`） |
| `db.*` | MySQL 连接：`host` / `port` / `database` / `username` / `password` / `max`（默认 4） |
| `session_ttl` | 会话有效期（秒，默认 7200） |
| `init_token` | 首次初始化令牌；空字符串表示关闭初始化接口 |
| `cors.origins` | 跨源 Origin 白名单（空数组 = 仅同源） |

对应环境变量：`LULA_ADMIN_HTTP_HOST`、`LULA_ADMIN_HTTP_PORT`、`LULA_ADMIN_WEB_ROOT`、`LULA_ADMIN_DB_HOST`、`LULA_ADMIN_DB_PORT`、`LULA_ADMIN_DB_DATABASE`、`LULA_ADMIN_DB_USERNAME`、`LULA_ADMIN_DB_PASSWORD`、`LULA_ADMIN_DB_MAX`、`LULA_ADMIN_SESSION_TTL`、`LULA_ADMIN_INIT_TOKEN`、`LULA_ADMIN_CORS_ORIGINS`。

前后端不同源时：前端配置的 `api.base` 指向后端地址，后端将前端 Origin 加入 `cors.origins`（或 `LULA_ADMIN_CORS_ORIGINS`，逗号分隔，不含路径与末尾斜杠）；修改后需重启。

## 常用命令

```bash
cd <runtime>
./lula scripts/admin/cli.lua sync --src <repo>/lula   # 同步 admin 源码（白名单复制）
./lula scripts/admin/cli.lua link --src <repo>/lula   # 开发期链接源码（仅 POSIX；Windows 用 sync）
./lula scripts/admin/cli.lua web --src <repo>         # 同步前端静态资源到 web/
./lula scripts/admin/cli.lua sql                     # 导入 admin.sql（建库/建表/种子，使用 config/admin.json 的 db 配置）
./lula scripts/admin/cli.lua test                     # 回归测试（无需 MySQL）
./lula scripts/admin/cli.lua doctor                   # 检查 runtime 完整性
./lula scripts/admin/cli.lua run                      # 启动服务（可选 --static-ttl <秒> 设置静态文件 Expires 缓存）
```

缺少 `--src` / `--runtime` 时可用环境变量 `LULA_ADMIN_SRC` / `LULA_ADMIN_RUNTIME` 指定，未设置时从脚本位置或当前目录向上探测（runtime 内执行 `sync`/`link` 时需显式给出 `--src`）。其余参数见 `./lula scripts/admin/cli.lua <command> --help`。

## 部署

- **PM2**：PM2 配置随 `init`/`sync`/`link` 同步为 `<runtime>/ecosystem.config.js`，在 `<runtime>` 目录执行 `pm2 start ecosystem.config.js`。默认运行目录为当前位置的 runtime（若从仓库源码目录直接启动则回退仓库下的 `app/`），可用环境变量 `LULA_ADMIN_RUNTIME` 覆盖；`cwd`、运行配置 `config/admin.json`（后端配置解析以进程 cwd 为基准）与日志 `<runtime>/logs/` 均按 runtime 解析。应用名由 `ecosystem.config.js` 的 `name`（或 `LULA_ADMIN_APP_NAME`）指定。
- **直接启动**：`cd <runtime> && ./lula scripts/admin/cli.lua run`（可选 `--static-ttl <秒>` 设置静态文件 `Expires` 缓存）；兼容入口 `./lula scripts/admin/httpd.lua`。
- **发布前 JS 压缩（可选）**：先执行 `cli.lua web`，再在 `tools/` 下运行 `npm ci && node minify-web.mjs --src <runtime>/web`，详见 [`tools/README.md`](tools/README.md)。
