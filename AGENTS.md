# AGENTS.md

Pear Admin Layui 4.x —— 基于 Layui + jQuery 的开箱即用后台管理前端模板（纯静态，无构建工具）。

## Project

- 技术栈：原生 HTML/CSS/JS + Layui 2.x（`web/component/layui/`）+ Pear 扩展组件（`web/component/pear/`）；无 `package.json` / 构建 / 测试脚本。
- 入口：`web/index.html`（后台主框架）、`web/login.html`（登录页）、`web/init.html`（初始化页）。
- 配置：`web/config/pear.config.yml`（默认）或 `web/config/pear.config.json`，由 `web/index.html` 中 `admin.setConfigurationPath()` 指定。
- 本地运行：因配置与菜单/视图均通过 XHR 加载，需在 `web/` 目录启动静态服务器（如 `cd web && python3 -m http.server 8080`），不能直接 `file://` 打开。
- 后台服务：admin 后端业务源码在 `lula/`（`lula/cli`、`lula/cli.cmd`、`lula/lualib/admin/`（含 CLI 入口 `cli.lua` 与 `cli/`）、`lula/tests/`、`lula/config/`、`lula/sql/`、`lula/ecosystem.config.js`），前端源码在 `web/`（`web/component/`、`web/admin/`、`web/view/`、`web/config/` 与入口页面），由 CLI 同步到 runtime 的 `<runtime>/web`；仓库根 `bootstrap` / `bootstrap.cmd` 为首次安装引导脚本；运行时目录（runtime）是任意路径的 lula 骨架（含宿主可执行文件与框架 `lualib/`、`scripts/`），不固定为 `app/`；本地 `app/` 只是其中一个被 `.gitignore` 忽略的 runtime 实例；完整 lula 框架在独立仓库维护。

## Commands

前端无构建/测试/lint 命令，改动后直接在浏览器验证页面即可。

后台服务命令统一通过 CLI 子命令执行（包装脚本 `lula/cli`（POSIX）与 `lula/cli.cmd`（Windows）同步到 runtime 根：在 runtime 内执行 `./cli <command>` 或 `cli.cmd <command>`，内部转发到 `lula/lualib/admin/cli.lua`，等价写法 `./lula lualib/admin/cli.lua <command>`；子命令实现在 `lula/lualib/admin/cli/*.lua`，模块名 `admin.cli.*`）。runtime 是任意路径的 lula 骨架目录（不固定为 `app/`，下用 `<runtime>` 表示），需新版 lula 宿主支持参数透传；lula 宿主默认 `package.path` 相对 cwd，执行时 cwd 必须是含 `lualib/` 的骨架目录（推荐在目标 runtime 内执行，`test`/`run` 必须如此）。

- 首次安装 runtime（**仓库根执行**；纯新骨架尚无 `<runtime>/cli`，由 `bootstrap` 定位骨架宿主并执行源码 `lualib/admin/cli.lua init`，安装 admin 源码 + 配置示例 + SQL 脚本（admin.sql / seed.sql / migrations）+ PM2 配置 + 测试 + 前端白名单；需预先准备 lula 骨架）：`./bootstrap --runtime <runtime>`（Windows：`bootstrap.cmd --runtime <runtime>`；`--src`/`--web` 默认 `<repo>/lula` 与 `<repo>/web`，可透传 `--link`、`--no-web`）
- 初始化 runtime（runtime 内重复执行/幂等；安装内容同上）：`cd <runtime> && ./cli init --runtime . --src <repo>/lula --web <repo>/web`
- 同步 admin 源码（白名单复制）：`cd <runtime> && ./cli sync --src <repo>/lula`
- 开发期链接 admin 源码（仅 POSIX；Windows 用 sync）：`cd <runtime> && ./cli link --src <repo>/lula`
- 同步前端资源到 `<runtime>/web`：`cd <runtime> && ./cli web --src <repo>/web`（`--src` 也可传仓库根 `<repo>`）
- 导入数据库基础表结构（仅建库/建表，不写入种子数据；使用 `config/admin.json` 的数据库配置；默认 `<runtime>/sql/admin.sql`，可 `--file FILE`；内置种子数据在 init.html 完成管理员初始化时执行 `sql/seed.sql` 写入）：`cd <runtime> && ./cli sql`
- 应用数据库增量迁移（按版本升序执行 `<runtime>/sql/migrations/*.sql` 未应用脚本并记录到 `lula_admin_migration`；新表/字段/菜单/权限/授权变更走此方式，`--status` 查看状态、`--dry-run` 预演）：`cd <runtime> && ./cli migrate`
- 后台回归测试（无需 MySQL）：`cd <runtime> && ./cli test`
- 启动后台服务：`cd <runtime> && ./cli run`（生产用 `pm2 start ecosystem.config.js`，该文件由 `sync`/`init`/`link` 同步到 runtime 根，PM2 入口为 `lualib/admin/cli.lua run`）
- 离线生成密码哈希（不连数据库；stdout 输出可直接填入 `lula_admin_user.password_hash` 的哈希串）：`cd <runtime> && ./cli passwd <明文>`（不传明文则从 stdin 读取）
- 检查 runtime 完整性：`cd <runtime> && ./cli doctor`
- 发布压缩前端 JS（可选，Node/npm；仅处理 `<runtime>/web` 发布产物）：先执行前端同步（`cli web`），再在 `tools/` 下 `npm ci && node minify-web.mjs --src <runtime>/web`（详见 `tools/README.md`）

## Architecture

- `web/component/pear/pear.js`：Layui 模块注册入口，`layui.config().extend()` 映射各模块，版本号在 `version` 字段。
- `web/component/pear/module/admin.js`：总控模块。读取配置 → 依次渲染 logo、菜单、菜单搜索、页体（page 或 tabPage）、消息中心、主题；暴露 `render` / `setConfigurationPath` / `setConfigurationProvider` / `getConfiguration` / `logout`，实例挂在 `window.PearAdmin`。主题与布局设置按登录用户隔离保存在 `localStorage`（`lula-admin:theme:u<用户ID>:<key>`，基于 `auth.currentUser()` 的用户 id；未获取到用户时使用 `guest` 作用域），注销后切换账号互不影响。
- `web/component/pear/module/menu.js`：侧边菜单渲染与交互（支持同步/异步数据；在线菜单由 `web/index.html` 调用 `auth.menu()` 获取 `GET /api/admin/menu` 按角色权限返回的数据后注入，静态 `data` 仅用于无后端静态模式；支持 `openType`：`_component` AJAX 加载片段、`_iframe`、`_layer` 弹层）。
- `web/component/pear/module/page.js` / `tabPage.js`：视图内容区。单页模式用 `page`，多标签页模式用 `tabPage`（`tab.enable` 控制；支持 session 记忆、preload、最大数量限制、右键/下拉关闭操作）。
- 其他模块：`auth.js`（后台认证与同源请求公共接口，对接 `/api/admin/*`：初始化/登录/登出/`me`/菜单，供 `web/init.html`、`web/login.html`、`web/index.html` 等业务页面调用）、`menuSearch.js`（菜单搜索）、`messageCenter.js`（站内消息）、`fullscreen.js`（全屏）、`button.js`（按钮 loading 动画）、`tools.js`（debounce、imageToBase64）、`editor.js`（富文本编辑器，基于 wangEditor 5，支持 textarea 同步、只读、全屏与暗色适配）、`qrcode.js`（二维码生成，基于 qrcode-generator，支持尺寸/纠错等级/静区/颜色、中心 logo 与 PNG 下载，适配暗色）、`notice.js`（轻量 Toast Notification 通知，支持类型/位置/进度条/操作按钮、实例更新，适配明暗主题与移动端）；第三方库封装在 `web/component/pear/module/extends/`（`yaml`、`toast`、`popup`、`nprogress`、`echarts`、`echartsTheme`、`count`、`wangeditor`、`qrcode-generator`）。
- 样式：`web/admin/css/`（框架样式，含 `variables.css` 主题变量与 `admin.dark.css` 暗色模式）、`web/component/pear/css/`（Pear 组件样式）。
- 示例页面：`web/view/` 下为 HTML 片段（非完整文档），由 `page`/`tabPage` 通过 AJAX 注入 `#content` 对应的 `.pear-page-content`。
- 后台（lula_admin）：`lula/lualib/admin/` 按 `core/`、`repo/`、`auth/`、`menu/`、`http/` 分层（`init.lua` 为组合根；`zlib/png.lua` 生成登录图形验证码，`auth/captcha.lua` 封装生成与校验，验证码摘要复用 challenge 的 `lula_state_hash` 绑定，无需表结构变更）；`lula/lualib/admin/cli.lua` 是跨平台脚手架/运维 CLI 入口（`cli/` 下的 `init`/`sync`/`link`/`web`/`sql`/`migrate`/`passwd`/`test`/`run`/`doctor` 子命令实现在 `lula/lualib/admin/cli/`，模块名 `admin.cli.*`；被 `require 'admin.cli'` 时仅导出 `main` 函数，供宿主脚本复用），`lula/cli` 与 `lula/cli.cmd` 为同步到 runtime 根的 CLI 包装脚本，仓库根 `bootstrap` / `bootstrap.cmd` 为纯新骨架的首次安装引导脚本；`lula/config/admin.example.json` 为运行配置示例；`lula/sql/admin.sql` 为 MySQL 基础表结构（建库/建表，同步到 runtime 后导入）；`lula/sql/seed.sql` 为内置种子数据（角色/权限/设置，init.html 初始化管理员时由后端事务内执行）；`lula/sql/migrations/` 为增量迁移脚本（规范见其 README，由 `migrate` 执行）；`lula/ecosystem.config.js` 为 PM2 配置（同步到 runtime 根，入口为 `lualib/admin/cli.lua run`，按 runtime 解析 `cwd`/配置/日志路径）；详见 `lula/README.md`。

## Conventions

- 新模块遵循 Layui 模块格式：`layui.define(['jquery', ...], function (exports) { "use strict"; ... exports('模块名', ...); })`，并在 `pear.js` 的 `extend()` 中注册。
- 弹层/提示统一使用 `popup`（`extends/popup.js`）或 `layer`，避免引入新库。
- `web/view/*.html` 只写页面片段（外层容器如 `.pear-container`），不写 `<html>/<head>/<body>`；页面专属脚本以 `layui.use([...])` 内联在片段底部；页面内菜单/跳转 href 相对 `web/` 根（如 `view/dashboard/index.html`）。
- 菜单项通过 `id` 关联标签页（`tab.index.id` 与固定首页节点 id `home` 一致）；菜单由后端 `GET /api/admin/menu` 按角色权限返回，首项固定为首页节点（管理员按 `dashboard:view` 指向 `view/dashboard/index.html`，其他用户指向 `view/dashboard/home.html`）；`menu:home` 为内置必选权限（创建角色自动绑定且不可取消），新增/调整业务菜单在权限管理或 `lula/sql/seed.sql`（初始种子）/ `lula/sql/migrations/`（增量）中维护。
- 配置同时维护 `web/config/pear.config.yml` 与 `web/config/pear.config.json` 时保持字段一致。
- 代码风格：Tab 缩进；中文注释；CSS 组件类以 `pear-` 前缀、模块样式文件名与模块同名（如 `web/component/pear/css/module/tabPage.css`）。
- 不要破坏现有模块公共 API 签名（如 `admin.js` 的 `logout` 返回 Promise）。

## 修改与贡献规范

- 最小改动：只改与需求相关的文件，不做无关重构或全文件格式化；diff 中不残留调试代码、临时文件、截图等杂物。
- 风格跟随所在文件：Tab 缩进为主，同一文件内保持一致；字符串/拼接/回调写法沿用文件现有习惯；公共逻辑加简短中文注释。
- 不引入运行时构建工具或新第三方依赖；发布期 JS 压缩工具单独放在 `tools/`（Terser，仅处理 `<runtime>/web`，源码保持明文，`tools/node_modules/` 不入库）；新能力优先复用 `web/component/pear/` 已有模块与 `web/component/pear/module/extends/` 封装，弹层用 `popup` 或 `layer`。
- 不直接改 `web/component/layui/` 第三方源码，扩展统一放在 `web/component/pear/` 并在 `web/component/pear/pear.js` 的 `extend()` 中注册。
- 公共 API 向后兼容：不改已有方法名/参数/返回类型，新增能力用可选参数或新方法；新增或变更公共 API 时同步更新 `API.md`。
- 配置字段改动同步 `web/config/pear.config.yml` 与 `web/config/pear.config.json`，并在代码中提供合理默认值。
- UI 改动需兼顾暗色模式（`admin.dark.css`）、侧栏折叠态（`.pear-mini`）和移动端（`@media (max-width: 768px)`）；颜色优先使用 `variables.css` 中的 CSS 变量，不硬编码主题色。
- 改动后需在 `web/` 目录启动静态服务器在浏览器中自测：框架改动验证 `/index.html`（源码 `web/index.html`），组件/示例改动验证对应 `web/view/` 页面。
- 后端 admin 改动只改 `lula/lualib/admin/`、`lula/sql/` 与 `lula/ecosystem.config.js` 源码（首次安装引导脚本在仓库根 `bootstrap` / `bootstrap.cmd`），不要直接改 runtime（如 `app/`）下的副本或链接；开发期用 `./cli link` 或 `./cli sync`，发布用 `./cli sync` 重新生成 runtime 中的业务文件。CLI 脚本保持跨平台与目录无关（不写死 `app/`，不依赖 shell 环境变量前缀语法，Windows 默认用复制）。后端 Lua 模块沿用 lualib 的 2 空格缩进风格。
- 线上库的表结构/字段/菜单/权限/角色授权增量变更写入 `lula/sql/migrations/<版本>_<描述>.sql`（只增不改、按 `code` 幂等 Upsert，规范见 `lula/sql/migrations/README.md`），用 `./cli migrate` 执行；内置种子数据仅在管理员初始化时执行 `lula/sql/seed.sql`，已上线库不要依赖重跑 `admin.sql` / `seed.sql`。

## Git 提交规范

- 分支：开发与 PR 均面向 `main` 分支，不同需求分开提交/开 PR。
- 提交信息格式：`<type>(<scope>): <简述>`，使用简洁中文描述改动。
  - `type`：`feat`（新功能）、`fix`（修复）、`perf`（性能/体验优化）、`docs`（文档）、`style`（样式/格式）、`refactor`（重构）、`chore`（构建/杂项）。
  - `scope`：模块或目录名，如 `admin`、`menu`、`tabPage`、`page`、`menuSearch`、`view/system`；范围明确时可省略。
  - 示例：`fix(tabPage): 修复 _iframe 标签页刷新无效`、`feat(menuSearch): 支持键盘上下选择`、`docs: 补充 API.md 使用说明`。
- 一次提交只做一件事；禁止使用 `update`、`修改`、`fix bug` 等无法说明改动的信息。
- 合并提交保留 Gitee PR 自动生成的格式（如 `!153 xxx Merge pull request !153 from xxx/main`），不要手动改写。
- 提交前检查：`git diff` 仅包含预期改动，无调试代码、临时脚本、截图、IDE 配置等；功能改动已在浏览器验证。
- 不提交密钥、账号、个人本地配置；不无故改写已推送的公共历史，同步上游后需重新验证。

## Notes

