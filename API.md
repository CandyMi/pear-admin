# API 文档

Pear Admin 所有对外暴露的 Layui 模块（`web/component/pear/pear.js` 中通过 `extend()` 注册，`layui.use([...])` 加载后以 `layui.<模块名>` 访问）。

```js
layui.use(['admin', 'popup'], function () {
    var admin = layui.admin;
    var popup = layui.popup;
});
```

| 模块 | 名称 | 说明 |
| --- | --- | --- |
| `web/component/pear/module/admin.js` | `admin` | 后台总控（配置、渲染、主题、注销、页面切换），实例同时挂载到 `window.PearAdmin` |
| `web/component/pear/module/auth.js` | `auth` | 后台认证与同源请求公共接口（初始化/登录/登出/用户信息/菜单） |
| `web/component/pear/module/menu.js` | `menu` | 侧边菜单 |
| `web/component/pear/module/page.js` | `page` | 单页内容容器 |
| `web/component/pear/module/tabPage.js` | `tabPage` | 多标签页内容容器 |
| `web/component/pear/module/menuSearch.js` | `menuSearch` | 菜单搜索弹层 |
| `web/component/pear/module/messageCenter.js` | `messageCenter` | 顶部消息中心 |
| `web/component/pear/module/fullscreen.js` | `fullscreen` | 全屏控制 |
| `web/component/pear/module/button.js` | `button` | 按钮 Loading |
| `web/component/pear/module/tools.js` | `tools` | 工具函数 |
| `web/component/pear/module/editor.js` | `editor` | 富文本编辑器（wangEditor 5 封装，含主题适配与 textarea 同步） |
| `web/component/pear/module/qrcode.js` | `qrcode` | 二维码生成（Canvas 渲染、中心 logo、PNG 下载） |
| `web/component/pear/module/notice.js` | `notice` | 轻量 Toast Notification 通知（堆叠、进度条、操作按钮、明暗主题适配） |
| `web/component/pear/module/extends/popup.js` | `popup` | 轻提示（基于 `layer.msg`） |
| `web/component/pear/module/extends/toast.js` | `toast` | iziToast 封装 |
| `web/component/pear/module/extends/count.js` | `count` | 数字滚动动画 |
| `web/component/pear/module/extends/nprogress.js` | `nprogress` | 顶部进度条（NProgress 0.2.0） |
| `web/component/pear/module/extends/yaml.js` | `yaml` | YAML 解析/加载 |
| `web/component/pear/module/extends/echarts.js` | `echarts` | ECharts（内注册了 `walden` 主题） |
| `web/component/pear/module/extends/echartsTheme.js` | `echartsTheme` | `walden` 主题配置对象 |
| `web/component/pear/module/extends/wangeditor.js` | `wangeditor` | wangEditor 5.1.23 富文本内核（UMD，仅末尾追加 Layui 注册） |
| `web/component/pear/module/extends/qrcode.js` | `qrcodeCore` | qrcode-generator 2.0.4 二维码内核（UMD，仅末尾追加 Layui 注册） |

---

## auth

后台认证与同源请求公共接口，单例，`layui.auth`。后端 API 默认前缀 `/api/admin`（可通过 `web/config/pear.config.yml` 的 `api.base` 配置，或调用 `setApiBase(base)` 覆盖），响应 `{ code, success, msg, data }`；除显式标记外，401 会清空标签缓存，弹出“登录已过期”提示窗（遮罩禁止当前页面操作，倒计时 3 秒）后跳转 `/login.html?redirect=<当前地址>`。跨源请求会自动携带 Cookie（`withCredentials: true`），后端需配置 CORS 与可信 Origin。

### 请求方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `request(method, path, data?, options?)` | `path` 相对 API 基础前缀（默认 `/api/admin`）；`options.auth === false` 时 401 不自动跳转 | 返回 `Promise<data>`，失败 reject `{ code, success, msg, data }`；自动携带 `X-Requested-With: XMLHttpRequest` 与 Cookie |
| `get(path, options?)` | — | GET 请求 |
| `post(path, data, options?)` | — | POST JSON 请求 |

### 后端接口便捷方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `initStatus()` | — | `GET /init` → `{ initialized, init_token_configured }` |
| `initAdmin(payload)` | `{ initToken, username, password }` | `POST /init`，初始化首个管理员账号（初始化的项目调用会返回 409） |
| `loginInit(prevNonce?)` | `prevNonce?`: 主动刷新验证码时的旧 nonce（服务端作废旧 challenge） | `GET /login-init`（旧 nonce 以 `?nonce=<旧nonce>` 传递）→ `{ nonce, captcha_enabled, captcha?, captcha_length? }`（开启图形验证码时 `captcha` 为 `data:image/png;base64,...`），同时下发一次性登录绑定 Cookie |
| `login(payload)` | `{ username, password, nonce, captcha? }` | `POST /login`，成功后后端下发 HttpOnly 会话 Cookie；开启图形验证码时需传 `captcha` |
| `logout()` | — | `POST /logout`，注销当前会话（失败也由调用方自行清理并跳转） |
| `bootstrap()` | — | `GET /bootstrap` → `{ user, menus, site }` 首页初始化聚合数据（一次请求/一次认证；成功后同步缓存当前用户，供 `hasPerm` 使用） |
| `me()` | — | `GET /me` → `{ user: { id, username, nickname, avatar, email, roles, permissions, is_super } }` |
| `menu()` | — | `GET /menu` → 当前用户 RBAC 可见菜单数组（首项固定为内置首页节点 `id=home`；具备 `dashboard:view` 的管理员指向 `view/dashboard/index.html`，其他用户指向 `view/dashboard/home.html`） |
| `siteInfo()` | — | `GET /site` → `{ site_name, announcement, page_size }`，需登录，所有已登录用户可读（站点名称、站点公告与默认分页大小；首页视图优先读 `currentSite()` 缓存避免重复请求） |
| `publicSiteInfo()` | — | `GET /site/public` → `{ site_name }`，无需登录（登录/初始化页显示站点名称） |

### 其他

| 方法 | 说明 |
| --- | --- |
| `currentUser()` | 返回已缓存的当前用户信息（调用 `me()` 或 `bootstrap()` 成功后可用；未加载时为 `null`） |
| `currentSite()` | 返回已缓存的站点信息（调用 `bootstrap()` 成功后可用；未加载时为 `null`） |
| `hasPerm(code)` | 是否具备指定权限码；超管恒为 `true`；依赖 `me()` 缓存 |
| `hasAnyPerm(codes)` | 是否具备任一权限码 |
| `clearCurrentUser()` | 清除缓存的当前用户信息与站点信息 |
| `setApiBase(base)` | 设置后端接口基础前缀；空/缺省恢复 `/api/admin`，自动去除末尾斜杠，返回生效值 |
| `getApiBase()` | 返回当前后端接口基础前缀 |
| `resolveRedirect(raw?)` | 解析登录后跳转地址，仅允许同源相对路径（禁止 `//`、`/\`、`login.html`/`init.html`） |
| `redirectToLogin()` | 主动处理登录失效：清空标签缓存，弹出“登录已过期”提示窗并禁止当前页面操作，3 秒后跳转登录页（带当前地址作为 `redirect`，同一页面只跳一次） |

```js
layui.use(['auth'], function () {
    var auth = layui.auth;
    auth.me().then(function (res) {
        // res.user
    });
});
```

---

## admin

后台总控模块，单例，`layui.admin` 与 `window.PearAdmin` 指向同一对象。

### 配置相关

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `setConfigurationPath(path)` | `path: string` 配置文件路径（`.yml` 走 `yaml.load`，其他按 JSON AJAX 读取） | 设置配置来源路径，默认 `pear.config.yml`，需在 `render()` 前调用 |
| `setConfigurationProvider(provider)` | `provider: () => Promise<object>` | 自定义配置加载器（后端接口等），需在 `render()` 前调用 |
| `configurationProvider()` | — | 默认配置加载实现，返回 `Promise` |
| `getConfiguration()` | — | 返回当前生效的配置对象 |
| `render(options?)` | `options` 省略时读取配置后渲染；传入对象时直接使用该配置 | 入口方法：依次渲染 logo、菜单、菜单搜索、内容区、消息中心、主题并启动 loader 隐藏 |
| `apply(configuration)` | `configuration: object` | 用指定配置对象执行渲染 |

### 实例与状态

| 属性 | 说明 |
| --- | --- |
| `instances.menu` | `menu.render()` 返回的 `menu` 实例 |
| `instances.tabPage` | 多标签模式下 `tabPage.render()` 实例 |
| `instances.page` | 单页模式下 `page.render()` 实例 |
| `configuration` | 当前配置对象 |
| `configurationPath` | 当前配置路径 |

### 页面控制

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `changePage(data)` | `{ id, title, url, type }`，`type` 可省略或 `_iframe` | 切换内容页；多标签模式下不存在则新建标签，否则只切换；单页模式直接替换 |
| `refresh()` | — | 刷新当前页面/标签（带顶部旋转动画） |
| `clearTabs()` | — | 清空多标签页 sessionStorage 缓存（多标签模式有效） |
| `logout(callback)` | `callback: () => Promise<boolean> \| void` | 设置注销逻辑；返回 `Promise<true>` 时视为注销成功并清空选项卡缓存 |

```js
admin.logout(function () {
    return new Promise(function (resolve) {
        resolve(true); // true = 注销成功，清空标签缓存
    });
});
```

### 主题与布局

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `themeRender(option)` | 配置对象 | 按当前登录用户作用域读取/写入 localStorage（`lula-admin:theme:<用户作用域>:<key>`）并应用全部主题/布局设置；未获取到当前用户时使用 `guest` 作用域 |
| `changeTheme()` | — | 从当前登录用户作用域的 `theme-color-color` 应用主色 CSS 变量 `--global-primary-color` |
| `menuSkin(theme)` | `'dark-theme' \| 'light-theme' \| 'primary-theme' \| 'navy-theme'` | 侧边菜单风格（深色 / 浅色 / 品牌色 / 藏青），同步写入 `data-menu-theme` 变量属性 |
| `headerSkin(theme)` | `'dark-theme' \| 'light-theme' \| 'auto-theme' \| 'side-theme'` | 顶部主题（深色 / 浅色 / 品牌色 / 跟随侧栏），同步写入 `data-header-theme` 变量属性 |
| `bannerSkin(theme)` | `boolean \| 'true'` | 通栏布局 |
| `switchTheme(checked)` | `boolean \| 'true'` | 暗色模式（`.pear-admin-dark`） |
| `footer(footer)` | `boolean \| 'true'` | 显示/隐藏页脚并调整内容区高度 |

### 各区域渲染（一般由 `render()` 内部调用）

`logoRender(param)`、`menuRender(param)`、`menuSearchRender(options)`、`bodyRender(param)`、`messageCenterRender(options)`、`keepLoad(param)`。可单独调用以接管某个区域的渲染。

### 配置对象主要字段（`pear.config.yml` / `.json`）

- `logo`: `{ title, image }`
- `menu`: `{ data, method, accordion, collapse, control, controlWidth, select, async }`（`data` 默认留空，`web/index.html` 通过 `auth.bootstrap()` 一次获取当前用户、菜单与站点信息后注入，`async: false`；菜单数据来自 `/api/admin/bootstrap`，等价于原来的 `/api/admin/menu`）
- `tab`: `{ enable, keepState, session, preload, max, index: { id, href, title } }`
- `theme`: `{ defaultColor, defaultMenu, defaultHeader, allowCustom, banner, dark }`（`defaultMenu` 支持 `dark-theme`/`light-theme`/`primary-theme`/`navy-theme`；`defaultHeader` 支持 `light-theme`/`dark-theme`/`auto-theme`/`side-theme`；夜间模式开启时暗色优先，菜单/顶栏统一暗色并使用白色文字/图标，`auto-theme` 品牌色顶栏保留；关闭夜间模式时菜单风格与顶栏风格按各自选择独立生效）
- 主题/布局设置按登录用户隔离保存在浏览器 `localStorage`（键为 `lula-admin:theme:u<用户ID>:<key>`，例如 `theme-color`、`theme-menu`、`theme-header`、`theme-banner`、`dark`、`muilt-tab`、`control`、`footer`、`auto-head`、`theme-color-color`、`theme-color-second`）；注销后切换账号各自读取自己的设置，首次登录无记录时使用本配置默认值。旧的全局主题键不再读取
- `colors`: `[{ id, name?, color, second }]`（`name` 为可选颜色名称，用于色块提示；`second` 为浅色底色）
- 主题色对比度衍生变量：`changeTheme()` 会按当前主题色计算并写入 `--global-primary-contrast`（主色背景上的文字色，白或 `#1f1f1f`）、`--global-primary-text`（浅色背景上的主色文字，必要时自动加深到 4.5:1 对比度）、`--global-primary-light`（深色背景上的主色文字，必要时自动提亮到 4.5:1 对比度）、`--global-primary-tint` / `--global-primary-hover`（品牌色背景上的选中/悬停叠加色，按文字深浅自动选加深或提亮，保证对比度不下降），按钮、开关、分页、日期、菜单选中态、品牌色菜单/顶栏等文字均使用这些变量。
- `other`: `{ keepLoad, autoHead, footer }`（`keepLoad` 为加载层最短展示时长毫秒数，默认 `0` 表示数据渲染完成立即隐藏）
- `header`: `{ message }`

---

## menu

侧边菜单渲染与交互。

### `menu.render(opt)`

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `elem` | — | 菜单容器元素 id（不带 `#`） |
| `async` | `true` | `true` 时从 `url` 请求数据，`false` 使用 `data` |
| `method` | `'GET'` | 请求方法（`GET` / `POST`） |
| `url` | — | 菜单接口/JSON 地址 |
| `data` | `[]` | 静态菜单数据；菜单项字段：`id`、`title`、`icon`、`type`（`0` 分组 / `1` 页面）、`href`、`openType`（`_component` / `_iframe` / `_layer` / `_blank`）、`children` |
| `parseData` | — | `data => void`，数据渲染前处理；传 `false` 跳过 |
| `defaultOpen` | — | 默认展开配置 |
| `defaultSelect` | — | 默认选中 |
| `control` | — | 多系统菜单容器 id（`false` 关闭） |
| `controlWidth` | `'auto'` | 多系统菜单宽度 |
| `accordion` | — | 手风琴模式 |
| `theme` | `'dark-theme'` | `'dark-theme' \| 'light-theme'` |
| `height` | `'100%'` | 菜单高度 |
| `change` | `function () {}` | 折叠/展开回调 |
| `done` | `function () {}` | 渲染完成回调 |

返回 `menu` 实例。

### 实例方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `click(clickEvent)` | `(dom, data) => void` | 绑定菜单项点击；`data` 含 `menuId`、`menuTitle`、`menuPath`、`menuIcon`、`menuUrl`、`menuType`、`menuOpenType` |
| `selectItem(pearId)` | 菜单 `id` | 选中并展开对应菜单 |
| `collapse(time?)` | — | 折叠/展开侧边栏 |
| `skin(skin)` | `'dark-theme' \| 'light-theme'` | 切换菜单皮肤 |
| `cache()` | — | 返回当前菜单数据（`this.option.data`） |

---

## page

单页内容容器（单标签模式）。

### `page.render(opt)`

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `elem` | — | 容器元素 id |
| `url` | — | 初始页面地址 |
| `title` | — | 标题 |
| `width` | `'100%'` | 宽度 |
| `height` | `'100%'` | 高度 |

返回 `page` 实例。

### 实例方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `changePage(options)` | `{ href, type }`，`type: '_iframe'` 使用 iframe，否则 AJAX 加载 HTML 片段 | 切换页面 |
| `refresh(loading)` | `loading: boolean` | 重新加载当前页，`true` 显示加载动画 |

---

## tabPage

多标签页内容容器。

### `tabPage.render(opt)`

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `elem` | — | 容器元素 id |
| `data` | — | 初始标签数组：`[{ id, title, url, type, close }]`，`type: '_iframe'` 走 iframe，否则 AJAX 片段；`close` 控制是否可关闭 |
| `index` | `0` | 初始选中标签下标 |
| `tool` | `true` | 显示右侧下拉工具（关闭当前/其他/全部） |
| `roll` | `true` | 显示左右滚动按钮 |
| `session` | `false` | 使用 sessionStorage 记忆标签数据 |
| `preload` | `false` | 预加载非激活标签页 |
| `tabMax` | — | 最大标签数（`false` 不限制） |
| `closeEvent` | — | `(id) => void` 关闭标签回调 |
| `success` | `function (id) {}` | 渲染完成回调 |
| `width` / `height` | `'100%'` | 尺寸 |

返回 `tabPage` 实例。

### 实例方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `changePage(opt)` | `{ id, title, url, type, close }` | 打开或切换到指定标签；超出 `tabMax` 会提示并忽略 |
| `click(callback)` | `(id) => void` | 监听标签切换并回调当前标签 id |
| `refresh(time?)` | `time: number \| boolean` | 刷新当前标签内容，`time` 非 `0/false` 时显示加载动画 |
| `positionTab()` | — | 将当前标签滚动到可视区域 |
| `removeTab(id?)` | `id` 省略时关闭所有可关闭标签 | 关闭指定/全部可关闭标签 |
| `removeCurrentTab()` | — | 关闭当前标签 |
| `removeOtherTab()` | — | 关闭除当前标签外的其他标签 |
| `changeTabTitleById(id, title)` | — | 修改指定标签标题 |
| `clear()` | — | 清除 sessionStorage 中的标签缓存 |

---

## menuSearch

菜单搜索弹层。

### `menuSearch.render(opt)`

| 选项 | 说明 |
| --- | --- |
| `elem` | 触发搜索弹层的元素选择器（如 `.menuSearch`） |
| `dataProvider` | `() => menuData[]`，返回树形菜单数据（一般传 `() => PearAdmin.instances.menu.cache()`） |
| `select` | `(node) => void`，选中搜索结果回调；`node` 形如 `{ id, title, url, type, openType }` |

返回 `menuSearch` 实例。交互支持输入过滤（500ms 防抖）、点击/回车/空格选中、上下键切换、Esc 关闭。

---

## messageCenter

顶部消息中心。

### `messageCenter.render(opt)`

| 选项 | 说明 |
| --- | --- |
| `elem` | 挂载容器选择器（如 `.message`） |
| `url` | 消息接口地址，返回 `{ code, success, data }`，`code === 200` 或 `success` 为真时渲染；`data` 为 `[{ title, children: [{ id, avatar, title, context, form, time }] }]` |
| `height` | 消息内容区高度（如 `'250px'`） |
| `data` | 数据字段定义，当前实现仅在 `url` 请求成功后使用接口返回的 `data` |

> 注意：当前 `render()` 仅在 `url != false` 时发起请求并渲染。

### 实例方法
| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `click(callback)` | `(id, title, context, form) => void` | 点击消息项回调 |

---

## fullscreen

全屏控制（单例对象）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `fullScreen(dom?)` | `dom` 为 CSS 选择器，省略则整个文档 | 进入全屏，返回 jQuery Promise |
| `fullClose()` | — | 退出全屏，返回 jQuery Promise |
| `isFullscreen()` | — | 当前全屏元素或 `false` |
| `onFullchange(func)` | `func: EventListener` | 监听全屏状态变化（自动兼容前缀事件） |

```js
fullscreen.fullScreen().then(function () { /* 已进入全屏 */ });
```

---

## button

按钮 Loading 状态（单例，实例方法）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `load(opt)` | `{ elem, time?, done? }` | 按钮进入 loading（禁用并显示旋转图标）；`time` 为毫秒，到期自动恢复并执行 `done` |
| `stop(success?)` | `success?: () => void` | 立即恢复按钮文本与可点击状态 |

```js
button.load({ elem: '.login', time: 1500, done: function () { /* ... */ } });
```

---

## tools

工具函数（单例对象）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `debounce(fn, time)` | `fn: (...args) => any`, `time: ms` | 返回防抖函数 |
| `imageToBase64(img)` | `img: HTMLImageElement` | 返回图片的 base64 dataURL |
| `formatDateTime(value, fallback?)` | `value`: 后端 UTC 时间字符串；`fallback`: 空值占位（默认 `'-'`） | 转换为本地时间字符串 `YYYY-MM-DD HH:mm:ss` |

---

## editor

富文本编辑器，基于 wangEditor 5 封装（内核 `web/component/pear/module/extends/wangeditor.js`，样式由 `web/component/pear/css/module/editor.css` 提供并已在 `pear.css` 引入）。浅色/暗色（`.pear-admin-dark`）变量已适配，暗色跟随后台“夜间模式”。

### `editor.render(options)`

返回实例对象。同一容器重复渲染会先销毁旧实例。

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `elem` | — | 必填，容器选择器或元素；传入 `textarea` 时自动在同级插入编辑区并隐藏 textarea，内容实时同步回 textarea |
| `height` | `300` | 编辑区高度，数字按 px，或传 CSS 长度字符串（通过 `.pear-editor` 的 `--pear-editor-height` 生效） |
| `value` | — | 初始 HTML；textarea 模式缺省取 textarea 初始值 |
| `placeholder` | `'请输入内容...'` | 占位提示 |
| `readonly` | `false` | 是否只读 |
| `mode` | `'default'` | `default` 完整工具栏 / `simple` 简洁工具栏 |
| `toolbar` | — | 工具栏配置：数组作为 `toolbarKeys`；对象透传 `createToolbar` 的 `config`（如 `excludeKeys`）；`false` 不显示工具栏 |
| `uploadImage` | 本地 base64 | 图片上传：对象透传 wangEditor 的 `MENU_CONF.uploadImage`（如 `{ server: '/api/admin/upload', fieldName: 'file' }`）；函数作为 `customUpload(file, insertFn)`；`false` 关闭并从默认工具栏移除上传按钮 |
| `editorConfig` | — | 透传更多 wangEditor 编辑器配置（如 `MENU_CONF`、`hoverbarKeys`、`maxLength` 等）；封装字段 `placeholder` / `readOnly` / `onChange` 优先 |
| `onChange` | — | 内容变化回调 `function(html, instance)` |
| `onCreated` | — | 创建完成（工具栏已就绪）回调 `function(instance)` |

### 实例方法

| 方法 | 说明 |
| --- | --- |
| `getHtml()` | 获取 HTML 内容（空内容为 `<p><br></p>`） |
| `getText()` | 获取纯文本 |
| `setHtml(html)` | 设置 HTML 内容，返回实例 |
| `clear()` | 清空内容，返回实例 |
| `focus()` / `blur()` | 聚焦 / 失焦，返回实例 |
| `setReadonly(bool)` | 切换只读（内部调用 `disable` / `enable`），返回实例 |
| `isReadonly()` | 是否只读 |
| `fullscreen()` | 切换全屏（与工具栏全屏按钮同效），返回实例 |
| `destroy()` | 销毁编辑器并还原容器（textarea 模式恢复 textarea 显示） |
| `getEditor()` / `getToolbar()` | 获取原始 wangEditor 编辑器 / 工具栏实例 |

`editor.destroy(elem)`：销毁指定容器（或 textarea）上的编辑器实例。

```js
layui.use(['editor'], function () {
    var editor = layui.editor;

    var rich = editor.render({
        elem: '#editorBasic',
        height: 320,
        value: '<p>初始内容</p>',
        onChange: function (html, instance) { /* 同步业务状态 */ }
    });

    rich.getHtml();
    rich.setHtml('<p>新内容</p>');
});
```

示例页面：`web/view/component/editor.html`。

---

## qrcode

二维码生成组件，基于 qrcode-generator 2.0.4 封装（内核 `web/component/pear/module/extends/qrcode.js`，样式由 `web/component/pear/css/module/qrcode.css` 提供并已在 `pear.css` 引入）。输出 Canvas 图片，始终保持白底黑码，暗色模式下同样可扫。

### `qrcode.render(options)`

返回实例对象。同一容器重复渲染会先销毁旧实例。

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `elem` | — | 必填，容器选择器或元素；渲染时会清空容器并插入 `<canvas>` |
| `text` | `''` | 二维码内容（字符串，支持中文/emoji，按 UTF-8 编码）；超出当前纠错等级容量时抛出错误 |
| `size` | `200` | 二维码显示边长（px），按 `devicePixelRatio`（限制 1~3）绘制高清 Canvas；窄屏下最大宽度 100% 自适应缩放 |
| `level` | `'M'` | 纠错等级：`L` / `M` / `Q` / `H`；配合中心 logo 建议 `Q` 或 `H` |
| `margin` | `4` | 静区模块数（四边留白，规范建议 ≥ 4） |
| `fgColor` | `'#000000'` | 深色模块颜色 |
| `bgColor` | `'#ffffff'` | 背景色（含静区与 logo 衬底），建议保持浅色保证可扫 |
| `logo` | — | 中心 logo 图片地址（同源 URL 或 base64/DataURL） |
| `logoSize` | `0.22` | logo 占画布边长的比例（限制 0.05~0.35），绘制时自动加背景色衬底 |
| `logoCors` | `false` | 跨域 logo 是否设置 `crossOrigin="anonymous"`（需服务端允许 CORS，否则无法下载） |
| `onLogoLoaded` | — | logo 加载完成回调 `function(instance)` |
| `onLogoError` | — | logo 加载失败回调 `function(src, instance)`；未传时输出控制台警告，仍显示无 logo 的二维码 |

### 实例方法

| 方法 | 说明 |
| --- | --- |
| `update(text)` | 更新二维码内容并重新生成，返回实例；生成失败（内容过长）时抛错且保留旧二维码 |
| `getCanvas()` | 获取当前 `<canvas>` 元素（销毁后返回 `null`） |
| `toDataURL(type?, quality?)` | 导出图片 DataURL（默认 `image/png`）；logo 跨域污染画布时抛错 |
| `download(filename?)` | 下载 PNG 图片，默认文件名 `qrcode.png`，返回实例 |
| `destroy()` | 销毁实例并清空容器、移除 `pear-qrcode` 类 |

`qrcode.destroy(elem)`：销毁指定容器上的二维码实例。

```js
layui.use(['qrcode'], function () {
    var qr = layui.qrcode.render({
        elem: '#qrcodeBox',
        text: 'https://www.pearadmin.com',
        size: 200,
        level: 'M',
        logo: '../../admin/images/logo.svg',
        logoSize: 0.22
    });

    qr.update('新的二维码内容');
    qr.download('qrcode.png');
    qr.destroy();
});
```

示例页面：`web/view/component/qrcode.html`。

---

## popup

基于 `layer.msg` 的轻提示（单例对象），图标 1/2/3，默认 1 秒自动关闭。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `success(msg, callback?)` | `msg: string`, `callback?: () => void` | 成功提示 |
| `failure(msg, callback?)` | 同上 | 失败提示 |
| `warning(msg)` | `msg: string` | 警告提示（无回调参数） |
| `warming(msg, callback?)` | 同 `success` | 警告提示（带回调，方法名即 `warming`） |

```js
popup.success("注销成功", function () { location.href = "./login.html"; });
```

---

## toast

iziToast 封装（单例对象）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `info(options)` / `success(options)` / `warning(options)` / `error(options)` / `question(options)` | iziToast 配置对象 | 不同主题提示 |
| `show(options)` | 配置对象 | 通用展示 |
| `settings(options)` | 配置对象 | 全局默认配置（会销毁已有实例） |
| `hide(options, $toast?, closedBy?)` | — | 关闭提示 |
| `destroy()` | — | 销毁所有提示并重置配置 |
| `setSetting(ref, option, value)` / `getSetting(ref, option)` | — | 读写指定提示实例配置 |

常用选项：`message`、`title`、`position`（`topLeft` / `topCenter` / `topRight` / `bottomLeft` / `bottomCenter` / `bottomRight` / `center`）、`timeout`、`color`、`icon`、`progressBarColor`。

```js
toast.success({ message: '保存成功' });
toast.info({ message: '提示内容', position: 'topCenter' });
```

---

## notice

轻量级 Toast Notification 通知组件（单例对象，基于 layui `jquery` 模块封装，样式 `web/component/pear/css/module/notice.css` 已在 `pear.css` 引入）。默认右上角堆叠显示、3 秒自动关闭，支持进度条、悬停暂停、操作按钮与实例更新，明暗主题与移动端自适应。

### 便捷方法

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `info(message, options?)` | `message: string \| Options`, `options?: Options` | 普通信息（蓝色） |
| `success(message, options?)` | 同上 | 成功（绿色） |
| `warning(message, options?)` | 同上 | 警告（橙色） |
| `error(message, options?)` | 同上 | 错误（红色） |
| `loading(message, options?)` | 同上 | 加载中（主题色，未显式指定 `timeout` 时默认不自动关闭） |
| `show(options)` | `Options \| string` | 通用展示，返回实例对象 |
| `close(target)` | `id: string \| 实例` | 关闭指定通知，返回是否关闭成功 |
| `closeAll(position?)` | `position?: string` | 关闭全部或指定位置的通知，返回 `notice` |
| `config(options?)` | 默认配置对象 | 合并全局默认配置；不传参时返回当前默认配置副本 |
| `destroy()` | — | 立即移除全部通知与容器（不影响全局默认配置） |

### 选项

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `id` | 自动生成 | 通知 id；同一 id 已存在时先移除旧通知 |
| `type` | `'info'` | `info` / `success` / `warning` / `error` / `loading` |
| `title` | `''` | 标题 |
| `message` | `''` | 内容文本 |
| `position` | `'top-right'` | `top-left` / `top-center` / `top-right` / `bottom-left` / `bottom-center` / `bottom-right`（兼容驼峰写法 `topRight` 等） |
| `timeout` | `3000` | 自动关闭时长（ms）；`0` 表示不自动关闭 |
| `close` | `true` | 是否显示关闭按钮 |
| `progress` | `false` | 是否显示自动关闭进度条（`timeout > 0` 时生效） |
| `pauseOnHover` | `true` | 鼠标悬停时暂停倒计时与进度条 |
| `closeOnClick` | `false` | 点击通知关闭 |
| `maxCount` | `5` | 同一位置最多同时显示的数量，超出时移除最早的通知；`0` 不限制 |
| `className` | `''` | 附加到通知元素的自定义类名 |
| `html` | `false` | `title` / `message` 是否按 HTML 解析（默认纯文本渲染，避免 XSS） |
| `buttons` | `[]` | 操作按钮数组 `[{ text, type: 'default' \| 'primary', onClick(instance) }]` |
| `onClose` | — | 关闭动画结束后回调 `function(instance)` |

### 实例对象

| 成员 | 说明 |
| --- | --- |
| `id` | 通知 id |
| `update(options)` | 更新类型/标题/内容/按钮等并重新计时（由 `loading` 更新为其它类型且未传 `timeout` 时恢复默认自动关闭时长），返回实例 |
| `close()` | 关闭当前通知，返回实例 |

```js
layui.use(['notice'], function () {
	var notice = layui.notice;

	notice.success('保存成功');
	notice.warning('磁盘空间不足', { title: '系统提示', position: 'bottomRight', timeout: 5000, progress: true });

	var current = notice.loading('正在提交...');
	current.update({ type: 'success', message: '提交成功', timeout: 2000 });

	notice.show({
		type: 'warning',
		title: '未保存的修改',
		message: '检测到表单内容已修改，是否保存？',
		timeout: 0,
		buttons: [
			{ text: '保存', type: 'primary', onClick: function (instance) { instance.close(); } },
			{ text: '忽略', onClick: function (instance) { instance.close(); } }
		]
	});
});
```

示例页面：`web/view/component/notice.html`。

---

## count

数字滚动动画（单例对象）。

### `count.up(targetEle, options)`

| 参数 | 说明 |
| --- | --- |
| `targetEle` | 目标元素 id（不带 `#`） |
| `options.num` | 最终数值 |
| `options.time` | 动画总时长（ms） |
| `options.regulator` | 调节参数，决定步进频率 |
| `options.bit` | 小数位数，默认 `0` |

```js
count.up("value1", { num: 1024, time: 2000, regulator: 10, bit: 0 });
```

---

## nprogress

NProgress 0.2.0（单例对象）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `start()` | — | 开始进度条 |
| `done(force?)` | `force: boolean` | 完成进度条 |
| `set(n)` | `0..1` | 设置进度 |
| `inc(amount?)` | — | 增加进度 |
| `configure(options)` | `{ minimum, template, easing, speed, trickle, trickleSpeed, showSpinner }` | 配置 |
| `isStarted()` | — | 是否进行中 |
| `trickle()` | — | 缓慢自增 |
| `promise($promise)` | jQuery Promise | 绑定 Promise 自动开始/结束 |

```js
nprogress.start();
nprogress.done();
```

---

## yaml

YAML 工具（单例对象）。

| 方法 | 参数 | 说明 |
| --- | --- | --- |
| `parse(yamlStr)` | YAML 字符串 | 解析为对象 |
| `load(path)` | 文件路径 | 加载并解析 YAML 文件（内部 AJAX） |

---

## echarts / echartsTheme

- `echarts`：完整 ECharts 库，已自动注册 `walden` 主题。常用：`echarts.init(dom, 'walden')` 返回图表实例，支持 `setOption(option)`、`resize()` 等标准 API。
- `echartsTheme`：`walden` 主题配置对象（`color`、`backgroundColor`、`textStyle`、`title` 等）。

```js
layui.use(['echarts'], function () {
    var echarts = layui.echarts;
    var chart = echarts.init(document.getElementById('chart'), 'walden');
    chart.setOption({ /* ... */ });
    window.addEventListener('resize', function () { chart.resize(); });
});
```

---

## 后端管理接口（lula/lualib/admin）

后端接口前缀 `/api/admin`，统一响应 `{ code, success, msg, data }`，除 `init`/`login-init`/`login`/`logout` 外均需登录，并按 RBAC 权限码校验（超管 `is_super=true` 直接放行，无权限返回 403）。失败响应可携带机器可读的 `data`（如登录 challenge 失效时 `data.reason = 'challenge_invalid'`、图形验证码失败时 `data.reason = 'captcha_invalid'`，登录页据此重新 `login-init` 刷新 nonce 与验证码）。

**登录图形验证码**：默认开启（`config/admin.json` 的 `captcha.enabled`，或环境变量 `LULA_ADMIN_CAPTCHA=true/false`）；`GET /api/admin/login-init` 返回 `{ nonce, captcha_enabled, captcha, captcha_length }`，`captcha_enabled=false` 时不返回 `captcha` 且登录不要求该字段；开启时 `captcha` 为 `data:image/png;base64,...`，`POST /api/admin/login` 需携带 `captcha`。验证码与 challenge 一次性绑定（摘要复用现有 `lula_state_hash` 字段保存 `sha256(state:验证码)`，**不新增表字段、无需数据库迁移**；校验失败同样消费 challenge）；可选配置 `captcha.length`（1..8，默认 4）、`captcha.width`（40..512，默认 120）、`captcha.height`（20..256，默认 40）、`captcha.legacy`（默认 `true` 旧版风格，`false` 开启抗 OCR 强化）。验证码图片依赖运行时 `libz` 与 `admin.zlib.png`。

**验证码刷新**：主动刷新验证码调用 `GET /api/admin/login-init?nonce=<旧nonce>`，服务端在生成新 challenge 成功后删除旧记录（删除失败只记日志，过期清理兜底）；登录页对用户手动点击刷新做 2 秒节流（时间戳写入 `sessionStorage`，页面刷新不会重置；冷却期内点击以 `popup.warning` 轻提示“验证码刷新过于频繁，请稍后再试”）。

**约定**：查询接口一律 `GET`（筛选/分页走 query string），写操作统一 `POST` + JSON 请求体（与 `http/security.lua` 的 POST 来源校验 `X-Requested-With` / Origin 白名单一致）。列表接口返回 `{ list, total, page, limit }`。

| 模块 | 接口 | 权限码 |
| --- | --- | --- |
| 用户管理 | `GET /api/admin/users`（`page/limit/keyword/status/role_id`） | `system:user:list` |
| | `POST /api/admin/users/create` | `system:user:create` |
| | `POST /api/admin/users/update` | `system:user:update` |
| | `POST /api/admin/users/delete` | `system:user:delete` |
| | `POST /api/admin/users/status`（启禁用，吊销会话） | `system:user:status` |
| | `POST /api/admin/users/password`（重置密码，吊销会话） | `system:user:password` |
| | `POST /api/admin/users/roles`（分配角色） | `system:user:roles` |
| 角色管理 | `GET /api/admin/roles`（同时允许 `system:user:list`/`system:user:roles` 读取下拉） | `system:role:list` |
| | `POST /api/admin/roles/create`、`/update`、`/delete`、`/permissions` | `system:role:create/update/delete/permissions` |
| 权限管理 | `GET /api/admin/permissions`（返回 `{ tree, list }`，同时允许 `system:role:permissions`） | `system:permission:list` |
| | `POST /api/admin/permissions/create`、`/update`、`/delete` | `system:permission:create/update/delete` |
| 日志管理 | `GET /api/admin/login-logs`（`page/limit/username/result/ip/start/end`） | `system:log:list` |
| | `GET /api/admin/operation-logs`（`page/limit/username/action/result/start/end`） | `system:log:operation` |
| 个人资料 | `POST /api/admin/me/update`（昵称/邮箱/头像） | `profile:update` |
| | `POST /api/admin/me/password`（原密码 + 新密码，保留当前会话吊销其他会话） | `profile:password` |
| 站点信息 | `GET /api/admin/site/public`（无需登录，仅返回站点名称，供登录/初始化页显示） | 无需权限 |
| | `GET /api/admin/site`（需登录，返回 `{ site_name, announcement, page_size }`，所有已登录用户可读） | 登录即可，无需权限码 |
| 首页初始化 | `GET /api/admin/bootstrap`（需登录，一次认证聚合返回 `{ user, menus, site }`，`site` 含 `site_name/announcement/page_size`；首页首屏使用，保留 `/me`、`/menu`、`/site` 独立接口） | 登录即可，无需权限码 |
| 仪表盘 | `GET /api/admin/dashboard/stats`（用户/角色数、今日登录、近 7 日趋势、最近登录；保留兼容字段 `site_name`/`announcement`，前端统一使用 `/api/admin/site`） | `dashboard:view` |
| 系统设置 | `GET /api/admin/settings`、`POST /api/admin/settings/update`（白名单键 `site_name`/`site_announcement`/`page_size`） | `system:setting:view` / `system:setting:update` |
| 危险操作 | `POST /api/admin/settings/danger/revoke-sessions`（强制全部下线，`keep_current` 可选） | `system:setting:danger:logout` |
| | `POST /api/admin/settings/danger/cleanup`（清理过期会话与登录 Challenge） | `system:setting:danger:cleanup` |
| | `POST /api/admin/settings/danger/clear-logs`（清理 N 天前登录日志，`days` 7-3650，默认 90；传 `all: 1/true` 时删除全部登录日志） | `system:setting:danger:log` |

**危险操作**：除权限码外服务端强制校验 `is_super === true`；前端默认先确认操作选项，再弹出再次确认提示，确认后才提交请求；其中「清理过期会话与登录 Challenge」无附加选项，只需确认一次（请求体不需要 `confirm`/`password` 字段，保留天数等参数仍按需传递）；全部危险操作与设置修改写入 `lula_admin_operation_log` 操作审计日志。

**系统设置边界**：`lula_admin_setting` 仅保存白名单运行时业务参数（站点名称：显示在后台顶栏/侧栏 logo 标题、浏览器标签与登录/初始化页顶部；站点公告：显示在所有登录用户首页顶部（管理员仪表盘与普通用户首页）；默认分页大小：用户/日志列表未显式传 `limit` 时作为默认 limit，前端列表初始分页大小同样读取该设置）；数据库连接、端口、CORS、`session_ttl`、`init_token` 等启动配置仍由 `config/admin.json` 或环境变量管理；`web/config/pear.config.yml` 界面配置不纳入数据库设置（站点名称优先于 `logo.title`，接口不可用时回退静态配置）。

**数据库**：`lula/sql/admin.sql` 负责建库与基础表结构（含 `lula_admin_operation_log`、`lula_admin_setting` 等表，**不写入种子数据**）；内置角色/菜单权限/角色授权/系统设置种子定义在 `lula/sql/seed.sql`，由 `init.html` 完成管理员初始化（`POST /api/admin/init`）时在事务内执行并绑定超级管理员；已上线库的增量变更（新表/字段/菜单/权限/角色授权）放在 `lula/sql/migrations/<版本>_<描述>.sql`，用 `./cli migrate` 执行并记录到 `lula_admin_migration`（只增不改、按 `code` 幂等 Upsert，规范见 `lula/sql/migrations/README.md`）。角色 `code` 为稳定标识（如 `admin` / `operator`，创建后不可修改），仅用于 SQL 查找、迁移定位与审计展示，不参与权限判断。

**菜单数据**：不再维护静态 `admin/data/menu.json`；菜单由 `GET /api/admin/menu` 按当前用户角色权限返回，首项固定为内置首页节点（`id=home`：具备 `dashboard:view` 的管理员指向 `view/dashboard/index.html`，其他用户指向 `view/dashboard/home.html`）；`admin/data/menu.json` 旧路径由服务端返回 403（防止未登录读取全量菜单）。`menu:home` 为内置必选权限：创建角色时自动绑定、分配角色权限时不可取消，权限管理页也不可编辑/删除。新增/调整业务菜单请在权限管理中维护，或写入 `lula/sql/seed.sql`（初始种子，仅初始化时执行）/ `lula/sql/migrations/`（增量）。

**首页**：`web/config/pear.config.yml` / `.json` 的 `tab.index` 默认为 `home` / `view/dashboard/home.html`；`web/index.html` 读取后端固定首页节点后按其 `href/title` 打开首页（管理员为仪表盘 `view/dashboard/index.html`，普通用户为通用首页 `view/dashboard/home.html`），不再回退到第一个可见业务页面或 403。
