# AGENTS.md

Pear Admin Layui 4.x —— 基于 Layui + jQuery 的开箱即用后台管理前端模板（纯静态，无构建工具）。

## Project

- 技术栈：原生 HTML/CSS/JS + Layui 2.x（`component/layui/`）+ Pear 扩展组件（`component/pear/`）；无 `package.json` / 构建 / 测试脚本。
- 入口：`index.html`（后台主框架）、`login.html`（登录页）。
- 配置：`config/pear.config.yml`（默认）或 `config/pear.config.json`，由 `index.html` 中 `admin.setConfigurationPath()` 指定。
- 本地运行：因配置与菜单/视图均通过 XHR 加载，需静态服务器（如 `python3 -m http.server 8080`），不能直接 `file://` 打开。

## Commands

无构建、测试、lint 命令。改动后直接在浏览器验证页面即可。

## Architecture

- `component/pear/pear.js`：Layui 模块注册入口，`layui.config().extend()` 映射各模块，版本号在 `version` 字段。
- `component/pear/module/admin.js`：总控模块。读取配置 → 依次渲染 logo、菜单、菜单搜索、页体（page 或 tabPage）、消息中心、主题；暴露 `render` / `setConfigurationPath` / `setConfigurationProvider` / `getConfiguration` / `logout`，实例挂在 `window.PearAdmin`。
- `component/pear/module/menu.js`：侧边菜单渲染与交互（同步/异步数据，数据源 `admin/data/menu.json`，支持 `openType`：`_component` AJAX 加载片段、`_iframe`、`_layer` 弹层）。
- `component/pear/module/page.js` / `tabPage.js`：视图内容区。单页模式用 `page`，多标签页模式用 `tabPage`（`tab.enable` 控制；支持 session 记忆、preload、最大数量限制、右键/下拉关闭操作）。
- 其他模块：`menuSearch.js`（菜单搜索）、`messageCenter.js`（站内消息）、`fullscreen.js`（全屏）、`button.js`（按钮 loading 动画）、`tools.js`（debounce、imageToBase64）；第三方库封装在 `module/extends/`（`yaml`、`toast`、`popup`、`nprogress`、`echarts`、`echartsTheme`、`count`）。
- 样式：`admin/css/`（框架样式，含 `variables.css` 主题变量与 `admin.dark.css` 暗色模式）、`component/pear/css/`（Pear 组件样式）。
- 示例页面：`view/` 下为 HTML 片段（非完整文档），由 `page`/`tabPage` 通过 AJAX 注入 `#content` 对应的 `.pear-page-content`。

## Conventions

- 新模块遵循 Layui 模块格式：`layui.define(['jquery', ...], function (exports) { "use strict"; ... exports('模块名', ...); })`，并在 `pear.js` 的 `extend()` 中注册。
- 弹层/提示统一使用 `popup`（`extends/popup.js`）或 `layer`，避免引入新库。
- `view/*.html` 只写页面片段（外层容器如 `.pear-container`），不写 `<html>/<head>/<body>`；页面专属脚本以 `layui.use([...])` 内联在片段底部。
- 菜单项通过 `id` 关联标签页（`tab.index.id` 建议与首页菜单 id 一致），新增菜单改 `admin/data/menu.json`。
- 配置同时维护 `config/pear.config.yml` 与 `config/pear.config.json` 时保持字段一致。
- 代码风格：Tab 缩进；中文注释；CSS 组件类以 `pear-` 前缀、模块样式文件名与模块同名（如 `component/pear/css/module/tabPage.css`）。
- 不要破坏现有模块公共 API 签名（如 `admin.js` 的 `logout` 返回 Promise）。

## 修改与贡献规范

- 最小改动：只改与需求相关的文件，不做无关重构或全文件格式化；diff 中不残留调试代码、临时文件、截图等杂物。
- 风格跟随所在文件：Tab 缩进为主，同一文件内保持一致；字符串/拼接/回调写法沿用文件现有习惯；公共逻辑加简短中文注释。
- 不引入构建工具或新第三方依赖（项目无包管理配置）；新能力优先复用 `component/pear/` 已有模块与 `module/extends/` 封装，弹层用 `popup` 或 `layer`。
- 不直接改 `component/layui/` 第三方源码，扩展统一放在 `component/pear/` 并在 `pear.js` 的 `extend()` 中注册。
- 公共 API 向后兼容：不改已有方法名/参数/返回类型，新增能力用可选参数或新方法；新增或变更公共 API 时同步更新 `API.md`。
- 配置字段改动同步 `config/pear.config.yml` 与 `config/pear.config.json`，并在代码中提供合理默认值。
- UI 改动需兼顾暗色模式（`admin.dark.css`）、侧栏折叠态（`.pear-mini`）和移动端（`@media (max-width: 768px)`）；颜色优先使用 `variables.css` 中的 CSS 变量，不硬编码主题色。
- 改动后需启动静态服务器在浏览器中自测：框架改动验证 `index.html`，组件/示例改动验证对应 `view/` 页面。

## Git 提交规范

- 分支：开发与 PR 均面向 `main` 分支，不同需求分开提交/开 PR。
- 提交信息格式：`<type>(<scope>): <简述>`，使用简洁中文描述改动。
  - `type`：`feat`（新功能）、`fix`（修复）、`perf`（性能/体验优化）、`docs`（文档）、`style`（样式/格式）、`refactor`（重构）、`chore`（构建/杂项）。
  - `scope`：模块或目录名，如 `admin`、`menu`、`tabPage`、`page`、`menuSearch`、`view/console`；范围明确时可省略。
  - 示例：`fix(tabPage): 修复 _iframe 标签页刷新无效`、`feat(menuSearch): 支持键盘上下选择`、`docs: 补充 API.md 使用说明`。
- 一次提交只做一件事；禁止使用 `update`、`修改`、`fix bug` 等无法说明改动的信息。
- 合并提交保留 Gitee PR 自动生成的格式（如 `!153 xxx Merge pull request !153 from xxx/main`），不要手动改写。
- 提交前检查：`git diff` 仅包含预期改动，无调试代码、临时脚本、截图、IDE 配置等；功能改动已在浏览器验证。
- 不提交密钥、账号、个人本地配置；不无故改写已推送的公共历史，同步上游后需重新验证。

## Notes

