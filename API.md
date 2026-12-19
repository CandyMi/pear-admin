# API 文档

Pear Admin 所有对外暴露的 Layui 模块（`component/pear/pear.js` 中通过 `extend()` 注册，`layui.use([...])` 加载后以 `layui.<模块名>` 访问）。

```js
layui.use(['admin', 'popup'], function () {
    var admin = layui.admin;
    var popup = layui.popup;
});
```

| 模块 | 名称 | 说明 |
| --- | --- | --- |
| `component/pear/module/admin.js` | `admin` | 后台总控（配置、渲染、主题、注销、页面切换），实例同时挂载到 `window.PearAdmin` |
| `component/pear/module/auth.js` | `auth` | 后台认证与同源请求公共接口（初始化/登录/登出/用户信息/菜单） |
| `component/pear/module/menu.js` | `menu` | 侧边菜单 |
| `component/pear/module/page.js` | `page` | 单页内容容器 |
| `component/pear/module/tabPage.js` | `tabPage` | 多标签页内容容器 |
| `component/pear/module/menuSearch.js` | `menuSearch` | 菜单搜索弹层 |
| `component/pear/module/messageCenter.js` | `messageCenter` | 顶部消息中心 |
| `component/pear/module/fullscreen.js` | `fullscreen` | 全屏控制 |
| `component/pear/module/button.js` | `button` | 按钮 Loading |
| `component/pear/module/tools.js` | `tools` | 工具函数 |
| `component/pear/module/extends/popup.js` | `popup` | 轻提示（基于 `layer.msg`） |
| `component/pear/module/extends/toast.js` | `toast` | iziToast 封装 |
| `component/pear/module/extends/count.js` | `count` | 数字滚动动画 |
| `component/pear/module/extends/nprogress.js` | `nprogress` | 顶部进度条（NProgress 0.2.0） |
| `component/pear/module/extends/yaml.js` | `yaml` | YAML 解析/加载 |
| `component/pear/module/extends/echarts.js` | `echarts` | ECharts（内注册了 `walden` 主题） |
| `component/pear/module/extends/echartsTheme.js` | `echartsTheme` | `walden` 主题配置对象 |

---

## auth

后台认证与同源请求公共接口，单例，`layui.auth`。后端 API 默认前缀 `/api/admin`（可通过 `config/pear.config.yml` 的 `api.base` 配置，或调用 `setApiBase(base)` 覆盖），响应 `{ code, success, msg, data }`；除显式标记外，401 会自动清空标签缓存并跳转 `/login.html?redirect=<当前地址>`。跨源请求会自动携带 Cookie（`withCredentials: true`），后端需配置 CORS 与可信 Origin。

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
| `loginInit()` | — | `GET /login-init` → `{ nonce }`，同时下发一次性登录绑定 Cookie |
| `login(payload)` | `{ username, password, nonce }` | `POST /login`，成功后后端下发 HttpOnly 会话 Cookie |
| `logout()` | — | `POST /logout`，注销当前会话（失败也由调用方自行清理并跳转） |
| `me()` | — | `GET /me` → `{ user: { id, username, nickname, avatar, email, roles, permissions, is_super } }` |
| `menu()` | — | `GET /menu` → 当前用户 RBAC 可见菜单数组（兼容 `menu.json` 结构） |

### 其他

| 方法 | 说明 |
| --- | --- |
| `setApiBase(base)` | 设置后端接口基础前缀；空/缺省恢复 `/api/admin`，自动去除末尾斜杠，返回生效值 |
| `getApiBase()` | 返回当前后端接口基础前缀 |
| `resolveRedirect(raw?)` | 解析登录后跳转地址，仅允许同源相对路径（禁止 `//`、`/\`、`login.html`/`init.html`） |
| `redirectToLogin()` | 主动跳转登录页（带当前地址作为 `redirect`，同一页面只跳一次） |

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
| `themeRender(option)` | 配置对象 | 读取/写入 localStorage 并应用全部主题设置 |
| `changeTheme()` | — | 从 `localStorage["theme-color-color"]` 应用主色 CSS 变量 `--global-primary-color` |
| `menuSkin(theme)` | `'dark-theme' \| 'light-theme'` | 侧边菜单主题 |
| `headerSkin(theme)` | `'dark-theme' \| 'light-theme' \| 'auto-theme'` | 顶部主题 |
| `bannerSkin(theme)` | `boolean \| 'true'` | 通栏布局 |
| `switchTheme(checked)` | `boolean \| 'true'` | 暗色模式（`.pear-admin-dark`） |
| `footer(footer)` | `boolean \| 'true'` | 显示/隐藏页脚并调整内容区高度 |

### 各区域渲染（一般由 `render()` 内部调用）

`logoRender(param)`、`menuRender(param)`、`menuSearchRender(options)`、`bodyRender(param)`、`messageCenterRender(options)`、`keepLoad(param)`。可单独调用以接管某个区域的渲染。

### 配置对象主要字段（`pear.config.yml` / `.json`）

- `logo`: `{ title, image }`
- `menu`: `{ data, method, accordion, collapse, control, controlWidth, select, async }`
- `tab`: `{ enable, keepState, session, preload, max, index: { id, href, title } }`
- `theme`: `{ defaultColor, defaultMenu, defaultHeader, allowCustom, banner, dark }`
- `colors`: `[{ id, color, second }]`
- `other`: `{ keepLoad, autoHead, footer }`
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
