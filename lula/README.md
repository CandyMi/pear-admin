# lula_admin

lula_admin 是基于 lula 框架的后台管理服务端业务模块（本目录为业务源码，不是完整的 lula 框架源码），提供初始化管理员、登录认证、服务端会话、RBAC 角色/权限/菜单、MySQL 存储与跨平台 CLI 脚手架。运行时需要一个 lula 骨架（宿主可执行文件 + 框架 `lualib/` + 框架 `scripts/`），该骨架放在任意路径的 **runtime** 目录中，不要求命名为 `app/`。

## 概念与分层

- **lula 骨架**（框架提供）：`lula`（Windows 为 `lula.exe`）+ 同目录平台动态库 + 框架 `lualib/`、`scripts/`。来自 lula 仓库的构建产物（`cmake --build build` 后的 `build/`）或平台发布包。
- **admin 业务源码**（本目录，唯一源码位置）：`lula/lualib/admin/`、`lula/scripts/admin/`、`lula/tests/`、`lula/config/admin.example.json`、`lula/sql/admin.sql`、`lula/ecosystem.config.js`。
- **runtime**（任意路径、目录名任意，不入库）：骨架 + 安装进来的 `lualib/admin`、`scripts/admin`、配置示例、SQL 脚本、PM2 配置、回归测试 + 前端白名单 `web/` + 实际配置 `config/admin.json`。本地现有的 `app/` 只是某个 runtime 实例。

## 目录结构

```
lula/
├── lualib/admin/                      # 后台业务模块（唯一源码位置）
│   ├── init.lua                       # 组合根: Admin({ config, db }):register(server)
│   ├── config.lua / db.lua            # 配置与 MySQL 连接池封装
│   ├── core/                          # logger / result / crypto / text / constants / validate / audit
│   ├── repo/                          # meta / user / auth / rbac / log / setting（SQL 数据访问）
│   ├── auth/                          # password / session / bootstrap / service
│   ├── service/                       # profile / user / role / permission / log / dashboard / setting（业务用例）
│   ├── menu/                          # builder（菜单树构建）/ service
│   └── http/                          # request / response / cookie / security / router / guard / api / routes / pages / timing
├── scripts/admin/
│   ├── cli.lua                        # 跨平台 CLI 入口: <lula> scripts/admin/cli.lua <command> [options]
│   ├── cli/                           # CLI 子命令与公共模块
│   │   ├── args.lua                   # 参数解析 (--key value / --key=value / 布尔开关 / --help)
│   │   ├── path.lua                   # 跨平台路径工具 ('/' 规范化、盘符、可执行名)
│   │   ├── fs.lua                     # 目录复制/删除/链接等 (基于框架 ccfs)
│   │   ├── env.lua                    # runtime / 源码 / 前端目录定位 (不写死目录名)
│   │   ├── init.lua / sync.lua / link.lua / web.lua / sql.lua / passwd.lua / test.lua / run.lua / doctor.lua
│   └── httpd.lua                      # 兼容启动入口: 等价于 `cli.lua run`
├── config/admin.example.json          # 运行配置示例
├── sql/admin.sql                      # MySQL 表结构与种子数据（同步到 runtime/sql/）
├── ecosystem.config.js                # PM2 配置（同步到 runtime 根）
└── tests/
    ├── admin_test.lua                 # 后台回归测试（无需 MySQL）
    └── cli_test.lua                   # CLI 公共模块测试（无需 MySQL）
```

## 搭建 runtime（脚手架方式）

前提：已准备好 lula 骨架目录（含 `lualib/ccompatible.lua`、`scripts/` 与平台可执行文件），且宿主为支持参数透传（`...`）的新版 lula。

1. 准备任意目录作为 runtime（示例 `/srv/lula-admin`），放入 lula 骨架。
2. 在 runtime 目录执行初始化，把 admin 业务源码、配置示例、SQL 脚本、PM2 配置、回归测试与前端白名单资源装入 runtime：

```bash
cd /srv/lula-admin
./lula scripts/admin/cli.lua init --runtime . --src /path/to/repo/lula --web /path/to/repo
```

Windows 下使用 `lula.exe`：

```bat
cd /d C:\srv\lula-admin
lula.exe scripts\admin\cli.lua init --runtime . --src C:\work\repo\lula --web C:\work\repo
```

3. 创建 `config/admin.json`（可从 `config/admin.example.json` 复制，配置 DB 与 `init_token`）。
4. 导入数据库（建库、建表与种子数据）：

```bash
cd /srv/lula-admin
./lula scripts/admin/cli.lua sql
```

`sql` 使用 `config/admin.json` 的 `db` 配置连接 MySQL，默认导入 `<runtime>/sql/admin.sql`（可用 `--file FILE` 指定其他 SQL 文件）；也可用 `mysql` 客户端手动导入（`mysql -h <host> -P <port> -u <user> -p < sql/admin.sql`）。
5. 运行 `test` / `doctor` 检查，再启动服务：

```bash
cd /srv/lula-admin
./lula scripts/admin/cli.lua test
./lula scripts/admin/cli.lua doctor
./lula scripts/admin/cli.lua run
# 或使用 PM2 托管（ecosystem.config.js 已随 init 同步到 runtime 根）
pm2 start ecosystem.config.js
```

说明：

- `init` 不会生成或复制 lula 框架骨架，也不会创建/覆盖 `config/admin.json`；重复执行是幂等的（同步安装 admin 源码、SQL 脚本、PM2 配置与前端白名单，不触碰实际配置与 `web/` 中白名单外文件）。
- 默认使用复制（跨平台）；`--link` 仅在 POSIX（macOS/Linux）下创建符号链接，`--no-web` 可跳过前端同步。
- 若前端源目录不在自动探测范围内，使用 `--web <前端静态资源根目录>` 指定。
- **cwd 约束**：lula 宿主默认 `package.path` 相对 cwd（`scripts/?.lua`、`lualib/?.lua`），后端的默认配置路径 `config/admin.json` 与 `web_root: "./web"` 也相对 cwd 解析，因此运行 lula 时 cwd 必须是包含 `lualib/` 的骨架目录（推荐就是目标 runtime）。`test`、`run`、`sql` 与 `passwd` 必须在目标 runtime 目录内执行；`init`、`sync`、`link`、`web`、`doctor` 可用 `--runtime <dir>` 指向其他 runtime。
- **PM2 配置**：`ecosystem.config.js` 随 `sync`/`init`/`link` 复制到 `<runtime>/ecosystem.config.js`，在 runtime 目录执行 `pm2 start ecosystem.config.js`。其 `cwd` 默认取本文件所在目录（已同步到 runtime 时即该 runtime；从源码目录直接启动时回退 `<repo>/app`），可用环境变量 `LULA_ADMIN_RUNTIME` 覆盖；默认 `LULA_ADMIN_CONFIG=<runtime>/config/admin.json`，日志写入 `<runtime>/logs/`。

## CLI 子命令

全局：`--debug` 出错时输出完整堆栈；`-h, --help` 显示帮助（也可用 `cli.lua help <command>`）。

| 子命令 | 用法 | 说明 |
| --- | --- | --- |
| `init` | `init --runtime DIR [--src DIR] [--web DIR] [--link] [--no-web]` | 初始化 runtime：安装 admin 源码 + 配置示例 + SQL 脚本 + PM2 配置 + 回归测试 + 前端白名单资源（要求 runtime 已有 lula 骨架） |
| `sync` | `sync [--src DIR] [--runtime DIR]` | 白名单复制 admin 源码：`lualib/admin`、`scripts/admin`、`config/admin.example.json`、`sql/admin.sql`、`ecosystem.config.js`、`tests/{admin_test,cli_test}.lua` |
| `link` | `link [--src DIR] [--runtime DIR]` | 开发期符号链接 `lualib/admin`、`scripts/admin`（仅 POSIX；配置示例、SQL 脚本、PM2 配置与测试仍按文件同步） |
| `web` | `web [--src REPO] [--runtime DIR] [--dst DIR]` | 同步前端白名单（`index.html`、`login.html`、`init.html`、`component/`、`admin/`、`view/`、`config/`）到 `<runtime>/web` |
| `sql` | `sql [--runtime DIR] [--file FILE]` | 使用 `config/admin.json` 的数据库配置导入 SQL（默认 `<runtime>/sql/admin.sql`），自动建库、建表与写入种子数据（无需 `mysql` 客户端；需在 runtime 目录内执行） |
| `passwd` | `passwd <password>` | 离线生成用户密码哈希（不连数据库；按当前 `admin.auth.password` 配置生成 `pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>`，stdout 仅输出一行哈希，供开发者手工写入 `lula_admin_user.password_hash` 或管理员重设密码；不传参数时从 stdin 读取，需在 runtime 目录内执行） |
| `test` | `test [--runtime DIR] [--test FILE]` | 在 runtime 内运行 `tests/cli_test.lua` 与 `tests/admin_test.lua`（无 MySQL） |
| `run` | `run [--runtime DIR] [--static-ttl SECONDS] [--timing] [--timing-origin ORIGIN]` | 启动 HTTP 服务（等价原 `scripts/admin/httpd.lua`）；`--static-ttl` 设置静态文件 `Expires` 缓存秒数；`--timing` 开启 Server-Timing 接口分段计时，`--timing-origin` 设置 `Timing-Allow-Origin` 白名单（逗号分隔） |
| `doctor` | `doctor [--runtime DIR]` | 检查骨架、admin 源码、前端、配置示例、SQL 脚本、PM2 配置、测试文件是否齐全 |

目录定位优先级（`--src`/`--runtime`/--web 之外）：

- 显式参数 > 环境变量 > 按标志文件向上探测（runtime 骨架标志 `lualib/ccompatible.lua` + `scripts/`；admin 源码标志 `lualib/admin/init.lua` + `scripts/admin/`；前端源标志 `index.html` + `component/`）。
- 常用环境变量：`LULA_ADMIN_RUNTIME`（runtime 目录，兼容旧名 `LULA_ADMIN_APP_DIR`）、`LULA_ADMIN_SRC`（admin 源码根）、`LULA_ADMIN_WEB_SRC` / `LULA_ADMIN_WEB_DST`（前端同步源/目标）。Windows 可用 `set LULA_ADMIN_RUNTIME=...` / PowerShell `$env:LULA_ADMIN_RUNTIME=...`。
- 其他运行配置环境变量：`LULA_ADMIN_CONFIG`、`LULA_ADMIN_HTTP_HOST/PORT`、`LULA_ADMIN_HTTP_TIMING`、`LULA_ADMIN_TIMING_ORIGINS`、`LULA_ADMIN_DB_*`、`LULA_ADMIN_SESSION_TTL`、`LULA_ADMIN_INIT_TOKEN`、`LULA_ADMIN_CORS_ORIGINS`（见 `lualib/admin/config.lua`）。

## 接口分段计时 (Server-Timing)

配置 `http.timing = true`（或 `run --timing`）后开启 httpd 计时，响应头 `Server-Timing` 输出各阶段耗时（整数毫秒）：

```lua
-- handler 签名: (req, res, method, timing) / 页面: (req, res, timing)
local rows = timing:run('nosql_find', function ()
  return repo:find(query)
end)
```

阶段名使用固定小写 ASCII 名称（如 `nosql_find`、`db_update`、`build`），不要拼入用户输入；未开启时 `timing:run` 直接执行函数，无额外开销。跨源读取 `Server-Timing` 需将前端 Origin 加入 `http.timing_origins`（或 `--timing-origin ORIGIN` / `LULA_ADMIN_TIMING_ORIGINS`，逗号分隔）；请求总耗时见访问日志 `duration`。

## 约定

- **唯一源码位置**：`lula/lualib/admin/`、`lula/scripts/admin/`、`lula/sql/admin.sql` 与 `lula/ecosystem.config.js`。不要直接修改 runtime（如 `app/`）下的副本或链接。
- **runtime 目录名/位置不固定**：不要把 `app/` 当作默认位置；脚本与文档通过参数或环境变量指定 runtime。
- **跨平台**：CLI 为纯 Lua 实现，不依赖 shell 语法；路径统一用 `/` 规范化（兼容 Windows 盘符），Windows 宿主可执行文件为 `lula.exe`，开发链接仅在 POSIX 可用（Windows 使用 `sync`）。
- **运行 cwd 约束**：见上文「搭建 runtime」说明。

## 跨源访问（前后端不同源）

默认只允许同源访问。若前端部署在其它源（例如 `http://127.0.0.1:8000` 调 `http://127.0.0.1:8080`）：

1. 前端 `config/pear.config.yml` / `config/pear.config.json` 设置 `api.base` 为后端地址：`http://127.0.0.1:8080/api/admin`。
2. 后端 `<runtime>/config/admin.json` 增加 `cors.origins` 白名单（精确到 `scheme://host[:port]`，不含路径/末尾斜杠），或使用环境变量 `LULA_ADMIN_CORS_ORIGINS=http://127.0.0.1:8000,http://localhost:8000`：

```json
"cors": {
  "origins": ["http://127.0.0.1:8000", "http://localhost:8000"]
}
```

配置非空时：服务会启用 httpd CORS（`credentials=true`，允许 `GET/POST/OPTIONS` 与 `X-Requested-With/Content-Type`，预检缓存 600 秒），并将同一白名单用于 POST 的 Origin 校验（`check_post`）。空数组或未配置 = 不启用 CORS、仅允许同源。修改配置后需重启服务。

## 数据库初始化

1. 配置 `<runtime>/config/admin.json`（可从 `lula/config/admin.example.json` 复制，填写 `db.*` 与 `init_token`）。
2. 在 runtime 目录执行导入（建库、建表与种子数据，使用 `config/admin.json` 的数据库配置；默认导入 `<runtime>/sql/admin.sql`，可 `--file FILE` 指定其他 SQL 文件）：

```bash
cd <runtime>
./lula scripts/admin/cli.lua sql
```

也可使用 `mysql` 客户端手动导入（`admin.sql` 内含 `CREATE DATABASE IF NOT EXISTS lula_admin` 与 `USE lula_admin`）：

```bash
mysql -h 127.0.0.1 -P 3306 -u root -p < <runtime>/sql/admin.sql
```

3. 启动后访问 `http://<host>:<port>/init.html` 完成初始化。`sql` 子命令要求在该 runtime 目录内执行，且数据库账号需具备建库/建表/写入权限；`admin.sql` 为幂等脚本，可重复导入。
