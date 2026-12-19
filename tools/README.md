# tools — 发布期前端 JS 压缩

本目录是仅发布期使用的 Node 工具（Terser），不参与运行时；开发源码 `component/`、`admin/`、`view/` 等保持明文。

## 用法

```bash
# 1. 先把明文前端同步到 <runtime>/web（在 runtime 目录执行；<repo> 为本仓库根目录）
cd <runtime> && ./lula scripts/admin/cli.lua web --src <repo>

# 2. 安装依赖并压缩 <runtime>/web
cd <repo>/tools
npm ci                         # 首次或依赖变更时
node minify-web.mjs --src <runtime>/web            # 默认: 自有 JS (component/pear/pear.js + component/pear/module/*.js)
node minify-web.mjs --src <runtime>/web --dry-run  # 只统计不写入
node minify-web.mjs --src <runtime>/web --all      # 全部 JS (含 layui/extends, 用于可行性验证)
```

不传 `--src` 时默认使用 `<runtime>/web`，runtime 解析顺序：`$LULA_ADMIN_RUNTIME` > 从当前目录向上探测 runtime 骨架（`lualib/ccompatible.lua` + `scripts/`）> `<repo>/app`。

## 范围与注意

- 默认排除 `component/layui/**`（官方已压缩）、`component/pear/module/extends/**`（第三方/封装）、`component/pear/font/**`。
- 只压缩/混淆局部标识符，不混淆属性名；不处理 HTML 内联 `<script>`。
- 原地覆盖 `<runtime>/web`；重新运行 `cli.lua web` 可恢复明文。runtime 目录与 `tools/node_modules/` 不提交。
- 压缩只提高阅读/逆向成本，不能替代后端权限校验；接口鉴权仍由 `lula/lualib/admin` 负责。
- 发布前功能验证需覆盖登录、初始化、主框架菜单、组件页加载（建议 Chromium + WebKit/Safari 引擎）。
