# lula_admin

基于 lula 框架的后台管理服务端。后端源码位于 `lula/`（`lualib/admin` 含 CLI 入口 `cli.lua` 与 `cli/` 子命令），前端源码位于 `web/`（同步到 runtime 的 `web/`），运行时由 lula 骨架 + admin 业务文件 + 前端静态资源组成。完整说明见 [`lula/README.md`](lula/README.md)。

## 目录结构

```
.
├── bootstrap / bootstrap.cmd       # 首次安装引导脚本 (纯新 lula 骨架 -> runtime; 不装入 runtime)
├── lula/                           # 后端源码（唯一源码位置）
│   ├── cli / cli.cmd               # CLI 包装脚本 (POSIX sh / Windows cmd, 同步到 runtime 根: ./cli 或 cli.cmd)
│   ├── lualib/admin/               # 业务模块（core / repo / auth / menu / http）与 CLI 入口 cli.lua + cli/ 子命令
│   ├── config/admin.example.json   # 运行配置示例
│   ├── sql/admin.sql               # MySQL 基础表结构（建库/建表，同步到 runtime/sql/）
│   ├── sql/seed.sql                # 内置种子数据（角色/权限/设置，init.html 初始化管理员时写入）
│   ├── sql/migrations/             # 数据库增量迁移脚本（规范见其 README，由 migrate 执行）
│   ├── ecosystem.config.js         # PM2 配置（同步到 runtime 根，按 runtime 解析路径）
│   └── tests/                      # 回归测试（无需 MySQL）
├── web/                            # 前端源码（唯一源码位置，同步到 runtime 的 web/）
│   ├── admin/ component/ view/ config/ # 前端静态资源
│   └── index.html login.html init.html # 前端入口页面
└── tools/                          # 发布期前端 JS 压缩（可选）
```

## 环境要求

- lula 骨架：新版 `lula`（Windows 为 `lula.exe`）+ 同目录平台动态库 + 框架 `lualib/`、`scripts/`；宿主需支持 `...` 参数透传
- MySQL 5.7+ / 8.0
- 可选：Node.js（仅发布期 JS 压缩）

## 快速开始

`<runtime>` 指任意路径的 lula 骨架目录（不要求命名为 `app/`），`<repo>` 指本仓库根目录。纯新骨架里还没有 `<runtime>/cli`（CLI 需由 admin 源码安装），因此**首次安装用仓库根的 `bootstrap`**；安装完成后，后续命令均在 `<runtime>` 目录内执行：`./cli`（Windows：`cli.cmd`）是同步到 runtime 根的 CLI 包装脚本，转发到 `./lula lualib/admin/cli.lua`；也可直接使用等价写法 `./lula lualib/admin/cli.lua <command>`（Windows：`lula.exe lualib\admin\cli.lua <command>`）。

```bash
# 0. 在仓库根引导首次安装：用 runtime 骨架的 lula 宿主执行源码里的 CLI，安装 admin 业务文件、
#    CLI 包装脚本 cli / cli.cmd、配置示例、SQL 脚本、测试、PM2 配置与前端静态资源
cd <repo>
./bootstrap --runtime <runtime>

# 以下步骤在 runtime 目录内执行
cd <runtime>

# 1. 复制 config/admin.example.json 为 config/admin.json，填写 db 与 init_token

# 2. 导入数据库基础表结构（只建库/建表，不写种子数据；使用 config/admin.json 的 db 配置）
./cli sql

# 3. 检查并启动
./cli doctor
./cli run
```

Windows 使用 `bootstrap.cmd` / `cli.cmd`：

```bat
cd /d C:\work\<repo>
bootstrap.cmd --runtime C:\srv\lula-admin
cd /d C:\srv\lula-admin
cli.cmd run
```

启动后访问 `http://<host>:<port>/init.html`，填写 `init_token` 创建首个管理员：初始化事务内会执行 `<runtime>/sql/seed.sql` 写入内置角色/权限/系统设置种子数据并绑定超级管理员；初始化完成后通过 `/login.html` 登录，后续增量变更按需执行 `./cli migrate`。`init` 不会创建或覆盖 `config/admin.json`，重复执行幂等。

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
| `captcha.*` | 登录图形验证码：`enabled`（默认 `true`）、`length`（1..8，默认 4）、`width`（40..512，默认 120）、`height`（20..256，默认 40）、`legacy`（默认 `true`，旧版点阵风格；`false` 开启抗 OCR 强化） |

对应环境变量：`LULA_ADMIN_HTTP_HOST`、`LULA_ADMIN_HTTP_PORT`、`LULA_ADMIN_WEB_ROOT`、`LULA_ADMIN_DB_HOST`、`LULA_ADMIN_DB_PORT`、`LULA_ADMIN_DB_DATABASE`、`LULA_ADMIN_DB_USERNAME`、`LULA_ADMIN_DB_PASSWORD`、`LULA_ADMIN_DB_MAX`、`LULA_ADMIN_SESSION_TTL`、`LULA_ADMIN_INIT_TOKEN`、`LULA_ADMIN_CORS_ORIGINS`、`LULA_ADMIN_CAPTCHA`。

前后端不同源时：前端配置的 `api.base` 指向后端地址，后端将前端 Origin 加入 `cors.origins`（或 `LULA_ADMIN_CORS_ORIGINS`，逗号分隔，不含路径与末尾斜杠）；修改后需重启。

## 常用命令

```bash
cd <runtime>
./cli sync --src <repo>/lula   # 同步 admin 源码（白名单复制）
./cli link --src <repo>/lula   # 开发期链接源码（仅 POSIX；Windows 用 sync）
./cli web --src <repo>/web     # 同步前端静态资源到 <runtime>/web（也可传仓库根 <repo>）
./cli sql                     # 导入 admin.sql（仅建库/建表结构，不写种子数据；使用 config/admin.json 的 db 配置）
./cli migrate                 # 应用 sql/migrations 增量迁移（初始化完成或已有库升级后按需执行）
./cli test                     # 回归测试（无需 MySQL）
./cli doctor                   # 检查 runtime 完整性
./cli run                      # 启动服务（可选 --static-ttl <秒> 设置静态文件 Expires 缓存）
```

缺少 `--src` / `--runtime` 时可用环境变量 `LULA_ADMIN_SRC` / `LULA_ADMIN_RUNTIME` 指定，未设置时从脚本位置或当前目录向上探测（runtime 内执行 `sync`/`link` 时需显式给出 `--src`）。其余参数见 `./cli <command> --help`。

## 部署

- **PM2**：PM2 配置随 `init`/`sync`/`link` 同步为 `<runtime>/ecosystem.config.js`，在 `<runtime>` 目录执行 `pm2 start ecosystem.config.js`。默认运行目录为当前位置的 runtime（若从仓库源码目录直接启动则回退仓库下的 `app/`），可用环境变量 `LULA_ADMIN_RUNTIME` 覆盖；`cwd`、运行配置 `config/admin.json`（后端配置解析以进程 cwd 为基准）与日志 `<runtime>/logs/` 均按 runtime 解析。应用名由 `ecosystem.config.js` 的 `name`（或 `LULA_ADMIN_APP_NAME`）指定。
- **直接启动**：`cd <runtime> && ./cli run`（可选 `--static-ttl <秒>` 设置静态文件 `Expires` 缓存）；也可直接调用 `./lula lualib/admin/cli.lua run`。
- **发布前 JS 压缩（可选）**：先执行 `cli web`，再在 `tools/` 下运行 `npm ci && node minify-web.mjs --src <runtime>/web`，详见 [`tools/README.md`](tools/README.md)。
