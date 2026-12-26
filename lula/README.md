# lula_admin

lula_admin 是基于 lula 框架的后台管理服务端业务模块（本目录为业务源码，不是完整的 lula 框架源码），提供初始化管理员、登录认证、服务端会话、RBAC 角色/权限/菜单、MySQL 存储与跨平台 CLI 脚手架。运行时需要一个 lula 骨架（宿主可执行文件 + 框架 `lualib/` + 框架 `scripts/`），该骨架放在任意路径的 **runtime** 目录中，不要求命名为 `app/`。

## 概念与分层

- **lula 骨架**（框架提供）：`lula`（Windows 为 `lula.exe`）+ 同目录平台动态库 + 框架 `lualib/`、`scripts/`。来自 lula 仓库的构建产物（`cmake --build build` 后的 `build/`）或平台发布包。
- **admin 业务源码**（本目录，唯一源码位置）：`lula/cli`、`lula/cli.cmd`（CLI 包装脚本）、`lula/lualib/admin/`（含 CLI 入口 `cli.lua` 与 `cli/` 子命令）、`lula/tests/`、`lula/config/admin.example.json`、`lula/sql/admin.sql`、`lula/sql/seed.sql`、`lula/sql/migrations/`、`lula/ecosystem.config.js`；仓库根 `bootstrap` / `bootstrap.cmd` 为首次安装引导脚本（不装入 runtime）。
- **runtime**（任意路径、目录名任意，不入库）：骨架 + 安装进来的 `cli` / `cli.cmd`（CLI 包装脚本）、`lualib/admin`（含 CLI 入口）、配置示例、SQL 脚本与迁移、PM2 配置、回归测试 + 前端白名单 `web/` + 实际配置 `config/admin.json`。本地现有的 `app/` 只是某个 runtime 实例。前端源码位于仓库根 `web/` 目录（入口 `web/index.html` 等），由 `web`/`init` 子命令同步到 runtime 的 `web/`。

## 目录结构

```
lula/
├── cli                                # POSIX CLI 包装脚本 (同步到 runtime 根, +x): ./cli <command> [options]
├── cli.cmd                            # Windows CLI 包装脚本 (同步到 runtime 根): cli.cmd <command> [options]
├── lualib/admin/                      # 后台业务模块 + CLI（唯一源码位置）
│   ├── init.lua                       # 组合根: Admin({ config, db }):register(server)
│   ├── config.lua / db.lua            # 配置与 MySQL 连接池封装
│   ├── cli.lua                        # 跨平台 CLI 入口: lula lualib/admin/cli.lua <command> [options] (由 cli/cli.cmd 包装)
│   ├── cli/                           # CLI 子命令与公共模块 (admin.cli.*)
│   │   ├── args.lua                   # 参数解析 (--key value / --key=value / 布尔开关 / --help)
│   │   ├── path.lua                   # 跨平台路径工具 ('/' 规范化、盘符、可执行名)
│   │   ├── fs.lua                     # 目录复制/删除/链接等 (基于框架 ccfs)
│   │   ├── env.lua                    # runtime / 源码 / 前端目录定位 (不写死目录名)
│   │   ├── init.lua / sync.lua / link.lua / web.lua / sql.lua / migrate.lua / passwd.lua / test.lua / run.lua / doctor.lua
│   ├── core/                          # logger / result / crypto / text / constants / validate / audit / paging
│   ├── repo/                          # meta / user / auth / rbac / log / setting（SQL 数据访问）
│   ├── auth/                          # password / session / bootstrap / service / captcha（登录图形验证码）
│   ├── service/                       # profile / user / role / permission / log / dashboard / setting（业务用例）
│   ├── menu/                          # builder（菜单树构建）/ service
│   ├── zlib/                          # png.lua（纯 Lua 文字转 PNG, 登录验证码图片生成, 依赖运行时 libz）
│   └── http/                          # request / response / cookie / security / router / guard / api / routes / pages / timing
├── config/admin.example.json          # 运行配置示例
├── sql/admin.sql                      # MySQL 基础表结构（建库/建表, 同步到 runtime/sql/）
├── sql/seed.sql                       # 内置种子数据（角色/权限/设置; init.html 初始化管理员时由后端事务内执行）
├── sql/migrations/                    # 数据库增量迁移脚本（约定见 sql/migrations/README.md, 由 migrate 执行）
├── ecosystem.config.js                # PM2 配置（同步到 runtime 根）
└── tests/
    ├── admin_test.lua                 # 后台回归测试（无需 MySQL）
    └── cli_test.lua                   # CLI 公共模块测试（无需 MySQL）
```

## 搭建 runtime（脚手架方式）

前提：已准备好 lula 骨架目录（含 `lualib/ccompatible.lua`、`scripts/` 与平台可执行文件），且宿主为支持参数透传（`...`）的新版 lula。

> 引导顺序：纯新骨架里还没有 `<runtime>/cli`（CLI 需由 admin 源码安装进来），因此**首次安装由仓库根 `bootstrap` 完成**：它定位骨架宿主并执行源码里的 `lula/lualib/admin/cli.lua init`。安装完成后，后续命令都在 runtime 目录内使用 `./cli` / `cli.cmd`。

1. 准备任意目录作为 runtime（示例 `/srv/lula-admin`），放入 lula 骨架。
2. 在**仓库根目录**执行引导，把 admin 业务源码、CLI 包装脚本 `cli` / `cli.cmd`、配置示例、SQL 脚本、PM2 配置、回归测试与前端白名单资源装入 runtime：

```bash
cd /path/to/repo
./bootstrap --runtime /srv/lula-admin
```

Windows 下使用 `bootstrap.cmd`（内部调用 `lula.exe`）：

```bat
cd /d C:\work\repo
bootstrap.cmd --runtime C:\srv\lula-admin
```

`--src` / `--web` 默认取 `<repo>/lula` 与 `<repo>/web`，一般无需指定；也可显式传入 `--src DIR`、`--web DIR`、`--link`、`--no-web`（透传给 `init`）。`--web` 支持直接传前端目录 `<repo>/web` 或仓库根 `<repo>`。`--runtime` 也可用环境变量 `LULA_ADMIN_RUNTIME`。

3. 创建 `config/admin.json`（可从 `config/admin.example.json` 复制，配置 DB 与 `init_token`）。
4. 导入数据库基础表结构（只建库/建表，不写入种子数据）：

```bash
cd /srv/lula-admin
./cli sql
```

`sql` 使用 `config/admin.json` 的 `db` 配置连接 MySQL，默认导入 `<runtime>/sql/admin.sql`（基础表结构，可用 `--file FILE` 指定其他 SQL 文件）；也可用 `mysql` 客户端手动导入（`mysql -h <host> -P <port> -u <user> -p < sql/admin.sql`）。
5. 运行 `test` / `doctor` 检查，再启动服务：

```bash
cd /srv/lula-admin
./cli test
./cli doctor
./cli run
# 或使用 PM2 托管（ecosystem.config.js 已随 init 同步到 runtime 根）
pm2 start ecosystem.config.js
```

6. 启动后访问 `http://<host>:<port>/init.html` 创建首个管理员：初始化事务内会执行 `<runtime>/sql/seed.sql` 写入内置角色 / 菜单权限 / 角色授权 / 系统设置（`sql/seed.sql` 由后端按 cwd 相对路径读取，需在 runtime 目录内启动），并绑定超级管理员；初始化完成后通过 `/login.html` 登录。
7. 如存在增量迁移脚本（`sql/migrations/*.sql`），初始化完成后按需执行：

```bash
cd /srv/lula-admin
./cli migrate
```

说明：

- `init` 不会生成或复制 lula 框架骨架，也不会创建/覆盖 `config/admin.json`；重复执行是幂等的（同步安装 CLI 包装脚本 `cli` / `cli.cmd`、admin 源码、SQL 脚本（admin.sql / seed.sql / migrations）、PM2 配置与前端白名单，不触碰实际配置与 `web/` 中白名单外文件）。
- 默认使用复制（跨平台）；`--link` 仅在 POSIX（macOS/Linux）下创建符号链接，`--no-web` 可跳过前端同步。
- 若前端源目录不在自动探测范围内，使用 `--web <前端静态资源根目录>` 指定（通常为 `<repo>/web`，也可传仓库根 `<repo>`）。
- **首次安装**：纯新骨架请先在仓库根执行 `./bootstrap --runtime <runtime>`（Windows：`bootstrap.cmd --runtime <runtime>`），它等价于用 runtime 宿主执行源码引导后的 `init`；安装完成后 runtime 内才有 `./cli`。
- **CLI 包装脚本**：`lula/cli`（POSIX sh）与 `lula/cli.cmd`（Windows cmd）随 `sync`/`init`/`link` 复制到 `<runtime>/cli`、`<runtime>/cli.cmd`（`cli` 在 POSIX 保留可执行权限），内部转发到 `lualib/admin/cli.lua`（`cli` 通过脚本所在目录定位同目录的 `lula` 与 `lualib/admin/cli.lua`，不依赖 PATH/shebang）。在 runtime 目录内执行 `./cli <command> [options]`（Windows：`cli.cmd <command> [options]`）；等价直接调用 `./lula lualib/admin/cli.lua <command> [options]`。
- **cwd 约束**：lula 宿主默认 `package.path` 相对 cwd（`scripts/?.lua`、`lualib/?.lua`），后端的默认配置路径 `config/admin.json` 与 `web_root: "./web"` 也相对 cwd 解析，因此运行 lula 时 cwd 必须是包含 `lualib/` 的骨架目录（推荐就是目标 runtime）。`test`、`run`、`sql`、`migrate` 与 `passwd` 必须在目标 runtime 目录内执行；`init`、`sync`、`link`、`web`、`doctor` 可用 `--runtime <dir>` 指向其他 runtime。初始化管理员时后端按 cwd 相对路径读取 `sql/seed.sql`，因此服务启动目录须为 runtime 根。
- **PM2 配置**：`ecosystem.config.js` 随 `sync`/`init`/`link` 复制到 `<runtime>/ecosystem.config.js`，在 runtime 目录执行 `pm2 start ecosystem.config.js`。其 `cwd` 默认取本文件所在目录（已同步到 runtime 时即该 runtime；从源码目录直接启动时回退 `<repo>/app`），可用环境变量 `LULA_ADMIN_RUNTIME` 覆盖；默认 `LULA_ADMIN_CONFIG=<runtime>/config/admin.json`，日志写入 `<runtime>/logs/`。

## CLI 子命令

全局：`--debug` 出错时输出完整堆栈；`-h, --help` 显示帮助（也可用 `./cli help <command>`）。

| 子命令 | 用法 | 说明 |
| --- | --- | --- |
| `init` | `init --runtime DIR [--src DIR] [--web DIR] [--link] [--no-web]` | 初始化 runtime：安装 admin 源码（含 CLI 入口 `lualib/admin/cli.lua`）+ CLI 包装脚本 `cli` / `cli.cmd` + 配置示例 + SQL 脚本（admin.sql / seed.sql / migrations）+ PM2 配置 + 回归测试 + 前端白名单资源（要求 runtime 已有 lula 骨架；纯新骨架首次安装请用仓库根 `bootstrap`） |
| `sync` | `sync [--src DIR] [--runtime DIR]` | 白名单复制 admin 源码：`cli`、`cli.cmd`（runtime 根包装脚本）、`lualib/admin`（含 CLI 入口与 `cli/`）、`config/admin.example.json`、`sql/admin.sql`、`sql/seed.sql`、`sql/migrations/`、`ecosystem.config.js`、`tests/{admin_test,cli_test}.lua` |
| `link` | `link [--src DIR] [--runtime DIR]` | 开发期符号链接 `lualib/admin`（仅 POSIX；`cli` / `cli.cmd` 包装脚本、配置示例、SQL 脚本、PM2 配置与测试仍按文件同步） |
| `web` | `web [--src DIR] [--runtime DIR] [--dst DIR]` | 同步前端白名单（`index.html`、`login.html`、`init.html`、`component/`、`admin/`、`view/`、`config/`）到 `<runtime>/web`；源目录默认自动探测 `<repo>/web`（也可传仓库根 `<repo>`） |
| `sql` | `sql [--runtime DIR] [--file FILE]` | 使用 `config/admin.json` 的数据库配置导入 SQL（默认 `<runtime>/sql/admin.sql`），自动建库、建表（**不写入种子数据**；内置角色/权限/系统设置在 init.html 初始化管理员时由 `sql/seed.sql` 写入；无需 `mysql` 客户端；需在 runtime 目录内执行） |
| `migrate` | `migrate [--runtime DIR] [--dir DIR] [--status] [--dry-run]` | 应用 `<runtime>/sql/migrations/*.sql` 增量迁移：按版本升序执行未应用脚本并记录到 `lula_admin_migration`（checksum 校验，已执行脚本被修改会报 drift 并停止）；`--status` 查看状态、`--dry-run` 预演；首次自动建迁移记录表；需在 runtime 目录内执行 |
| `passwd` | `passwd <password>` | 离线生成用户密码哈希（不连数据库；按当前 `admin.auth.password` 配置生成 `pbkdf2$sha256$iter=120000$<salt_hex>$<hash_hex>`，stdout 仅输出一行哈希，供开发者手工写入 `lula_admin_user.password_hash` 或管理员重设密码；不传参数时从 stdin 读取，需在 runtime 目录内执行） |
| `test` | `test [--runtime DIR] [--test FILE]` | 在 runtime 内运行 `tests/cli_test.lua` 与 `tests/admin_test.lua`（无 MySQL） |
| `run` | `run [--runtime DIR] [--static-ttl SECONDS] [--timing] [--timing-origin ORIGIN]` | 启动 HTTP 服务；`--static-ttl` 设置静态文件 `Expires` 缓存秒数；`--timing` 开启 Server-Timing 接口分段计时，`--timing-origin` 设置 `Timing-Allow-Origin` 白名单（逗号分隔） |
| `doctor` | `doctor [--runtime DIR]` | 检查骨架、admin 源码、CLI 入口（`lualib/admin/cli.lua`）与包装脚本、前端、配置示例、SQL 脚本（admin/seed）、迁移目录、PM2 配置、测试文件是否齐全 |

目录定位优先级（`--src`/`--runtime`/--web 之外）：

- 显式参数 > 环境变量 > 按标志文件向上探测（runtime 骨架标志 `lualib/ccompatible.lua` + `scripts/`；admin 源码标志 `lualib/admin/init.lua` + `lualib/admin/cli.lua`；前端源标志 `index.html` + `component/`，探测目录本身或其 `web/` 子目录，runtime 骨架目录跳过）。
- 常用环境变量：`LULA_ADMIN_RUNTIME`（runtime 目录，兼容旧名 `LULA_ADMIN_APP_DIR`）、`LULA_ADMIN_SRC`（admin 源码根）、`LULA_ADMIN_WEB_SRC` / `LULA_ADMIN_WEB_DST`（前端同步源/目标）。Windows 可用 `set LULA_ADMIN_RUNTIME=...` / PowerShell `$env:LULA_ADMIN_RUNTIME=...`。
- 其他运行配置环境变量：`LULA_ADMIN_CONFIG`、`LULA_ADMIN_HTTP_HOST/PORT`、`LULA_ADMIN_HTTP_TIMING`、`LULA_ADMIN_TIMING_ORIGINS`、`LULA_ADMIN_DB_*`、`LULA_ADMIN_SESSION_TTL`、`LULA_ADMIN_INIT_TOKEN`、`LULA_ADMIN_CORS_ORIGINS`、`LULA_ADMIN_CAPTCHA`（见 `lualib/admin/config.lua`）。
- 登录图形验证码默认开启（`captcha.enabled=true`，默认旧版 `legacy=true` 风格）；`config/admin.json` 的 `captcha.{enabled,length,width,height,legacy}` 可调整，验证码图片由 `lualib/admin/zlib/png.lua` 生成，运行时需系统 `libz` 可用（lula 框架 `lualib/zlib` 加载）。验证码摘要复用现有 `lula_admin_login_challenge.lula_state_hash` 字段（`sha256(state:验证码)`），不新增表字段，无需 `./cli migrate`。主动刷新时登录页传旧 `nonce` 作废旧 challenge。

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

- **唯一源码位置**：`lula/lualib/admin/`（含 CLI 入口与 `cli/`）、`lula/sql/` 与 `lula/ecosystem.config.js`。不要直接修改 runtime（如 `app/`）下的副本或链接。
- **runtime 目录名/位置不固定**：不要把 `app/` 当作默认位置；脚本与文档通过参数或环境变量指定 runtime。
- **跨平台**：CLI 为纯 Lua 实现（`lualib/admin/cli.lua` + `cli/`），不依赖 shell 语法；路径统一用 `/` 规范化（兼容 Windows 盘符），Windows 宿主可执行文件为 `lula.exe`（通过 `cli.cmd <command>` 或 `lula.exe lualib\admin\cli.lua <command>` 调用），首次安装用仓库根 `bootstrap.cmd`；开发链接仅在 POSIX 可用（Windows 使用 `sync`）。
- **运行 cwd 约束**：见上文「搭建 runtime」说明。

## 跨源访问（前后端不同源）

默认只允许同源访问。若前端部署在其它源（例如 `http://127.0.0.1:8000` 调 `http://127.0.0.1:8080`）：

1. 前端 `web/config/pear.config.yml` / `web/config/pear.config.json` 设置 `api.base` 为后端地址：`http://127.0.0.1:8080/api/admin`。
2. 后端 `<runtime>/config/admin.json` 增加 `cors.origins` 白名单（精确到 `scheme://host[:port]`，不含路径/末尾斜杠），或使用环境变量 `LULA_ADMIN_CORS_ORIGINS=http://127.0.0.1:8000,http://localhost:8000`：

```json
"cors": {
  "origins": ["http://127.0.0.1:8000", "http://localhost:8000"]
}
```

配置非空时：服务会启用 httpd CORS（`credentials=true`，允许 `GET/POST/OPTIONS` 与 `X-Requested-With/Content-Type`，预检缓存 600 秒），并将同一白名单用于 POST 的 Origin 校验（`check_post`）。空数组或未配置 = 不启用 CORS、仅允许同源。修改配置后需重启服务。

## 数据库初始化

1. 配置 `<runtime>/config/admin.json`（可从 `lula/config/admin.example.json` 复制，填写 `db.*` 与 `init_token`）。
2. 在 runtime 目录执行导入基础表结构（建库/建表，不写种子数据，使用 `config/admin.json` 的数据库配置；默认导入 `<runtime>/sql/admin.sql`，可 `--file FILE` 指定其他 SQL 文件）：

```bash
cd <runtime>
./cli sql
```

也可使用 `mysql` 客户端手动导入（`admin.sql` 内含 `CREATE DATABASE IF NOT EXISTS lula_admin` 与 `USE lula_admin`）：

```bash
mysql -h 127.0.0.1 -P 3306 -u root -p < <runtime>/sql/admin.sql
```

3. 启动后访问 `http://<host>:<port>/init.html` 完成管理员初始化：同一事务内执行 `<runtime>/sql/seed.sql` 写入内置角色 / 菜单权限 / 角色授权 / 系统设置，并创建管理员、绑定超级管理员；种子失败随事务回滚，可修正后重试。`sql` 子命令要求在该 runtime 目录内执行，且数据库账号需具备建库/建表/写入权限；`admin.sql` 为幂等建表脚本，仅建议用于全新初始化建表。

## 数据库增量迁移

已上线/已有数据的数据库要新增业务表、字段或菜单/权限/角色授权时，使用 `sql/migrations/` 版本化迁移脚本（新环境先 `./cli sql` 建表并通过 `/init.html` 完成初始化写入种子数据，再按需迁移）：

1. 新功能把变更写成 `<repo>/lula/sql/migrations/<版本>_<描述>.sql`（只增不改、自身尽量幂等、禁止 `CREATE DATABASE`/`USE`）；菜单/权限按 `code` Upsert，父子关系用子查询取 `id`，模板与规范见 `lula/sql/migrations/README.md`。
2. 同步源码到 runtime（`sync`/`init`/`link` 会复制 `sql/seed.sql` 与 `sql/migrations/`）。
3. 备份后在 runtime 目录执行：

```bash
cd <runtime>
./cli migrate --status    # 已执行 / 待执行 / 脚本变更 (drift) / 缺失脚本
./cli migrate --dry-run   # 预演本次将执行的脚本
./cli migrate             # 应用全部待执行脚本并写入 lula_admin_migration
```

- 首次执行 `migrate` 会自动创建 `lula_admin_migration` 表（无需先改库）；执行记录包含 `version`（脚本文件名去 `.sql`）、`checksum`（脚本 sha256）、`applied_at`、`applied_by`。
- 已执行脚本内容被改动（checksum 不一致）会报 `drift` 并停止；修正请新增迁移脚本。单个脚本执行失败不会写入记录，且 MySQL DDL 无法回滚，脚本需尽量幂等。
- 新环境：`sql` 建表 → `/init.html` 初始化（写入种子数据）→ 按需 `migrate`；已有环境：同步后直接 `migrate`。
- 菜单/权限与接口权限码需与后端 `require_perm` 保持一致；超管无需绑定新权限，普通角色按 `role.code` + `permission.code` 授权（`role.code` 仅作稳定标识供 SQL 查找/迁移/审计使用，不参与权限判断；也可在后台「权限管理 / 角色管理」临时维护，但多环境一致性以迁移脚本为准）。
